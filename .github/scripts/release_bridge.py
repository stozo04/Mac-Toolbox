"""Mac launch agent and GitHub Linux publisher. Only the Mac builds tagged code."""

import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

REPO = "stozo04/Mac-Toolbox"
OWNER_ID = 15987463
NOTES = "Sources/Toolbox/Support/ReleaseNotes.swift"
ROOT = Path(__file__).resolve().parents[2]
os.environ["GH_REPO"] = REPO


def run(*args):
    return subprocess.check_output(args, text=True).strip()


def api(path, *args):
    return json.loads(run("gh", "api", f"repos/{REPO}/{path}", *args))


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def version(tag):
    return tuple(map(int, tag[1:].split("."))) if re.fullmatch(r"v\d+\.\d+\.\d+", tag) else ()


def asset(tag):
    return f"Toolbox-{tag[1:]}-macOS-Apple-Silicon.dmg"


def releases():
    return json.loads(run("gh", "release", "list", "--limit", "1000",
                          "--json", "tagName,isDraft,isPrerelease"))


def latest(rows):
    return max((r["tagName"] for r in rows if not r["isDraft"] and not r["isPrerelease"]
                and version(r["tagName"])), key=version)


def check_tag(tag, commit):
    require(version(tag) and re.fullmatch("[0-9a-f]{40}", commit), "Invalid release identity")
    require(api(f"git/ref/tags/{tag}")["object"]["sha"] == commit, "Tag moved")
    require(commit in run("git", "rev-list", "--first-parent", "origin/main").splitlines(),
            "Tag must point at a main commit")
    needle = f'static let current = "{tag[1:]}"'
    require(needle in run("git", "show", f"{commit}:{NOTES}") and
            needle not in run("git", "show", f"{commit}^1:{NOTES}"), "Wrong version commit")
    runs = api(f"actions/workflows/ci.yml/runs?event=push&branch=main&head_sha={commit}")["workflow_runs"]
    require(runs, "No main CI run")
    jobs = api(f"actions/runs/{runs[0]['id']}/jobs")["jobs"]
    passed = {job["name"] for job in jobs if job["conclusion"] == "success"}
    require({"Scripts", "tag / Tag version"} <= passed, "Main checks or tagging incomplete")


def next_tag(rows, refs):
    # v0.21.1 is the first locally staged release. Earlier changes ship in its notes.
    floor = max(version(latest(rows)), (0, 21, 0))
    pending = sorted((tag for tag in refs if version(tag) > floor), key=version)
    if not pending:
        return None
    tag = pending[0]
    require(not any(r["tagName"] == tag for r in rows), f"Inspect existing draft or prerelease for {tag}")
    return tag


def paused():
    return run("gh", "variable", "list", "--json", "name,value",
               "--jq", '.[] | select(.name=="PAUSE_RELEASES") | .value').lower() == "true"


def dispatch(pending):
    handoff = json.loads(pending.read_text())
    if not api("releases/" + handoff["draft"])["draft"]:
        pending.unlink()
        return
    print("Dispatching", handoff, flush=True)
    fields = [arg for key, value in handoff.items() for arg in ("-f", f"{key}={value}")]
    run("gh", "workflow", "run", "release.yml", "--ref", "main", *fields)
    pending.rename(pending.with_name(handoff["tag"] + ".sent"))


def stage():
    require(sys.platform == "darwin" and run("git", "remote", "get-url", "origin") ==
            f"https://github.com/{REPO}.git", "Use the dedicated release checkout")
    if paused():
        return
    pending = ROOT.parent / "pending.json"
    if pending.exists():
        dispatch(pending)
        return
    refs = {line.split("/")[-1]: line.split()[0] for line in
            run("git", "ls-remote", "--refs", "origin", "refs/tags/v*").splitlines()}
    rows = releases()
    tag = next_tag(rows, refs)
    if not tag:
        return
    commit = refs[tag]
    run("git", "fetch", "--no-tags", "origin", "main:refs/remotes/origin/main")
    check_tag(tag, commit)
    require(json.loads(run("gh", "api", "user"))["id"] == OWNER_ID, "Unexpected release account")
    # release.sh refuses any refetched commit that differs from this local pin.
    ref = f"refs/tags/{tag}"
    if not run("git", "tag", "--list", tag):
        run("git", "update-ref", ref, commit, "")
    require(run("git", "rev-parse", ref) == commit, "Local tag conflict")
    log = ROOT.parent / f"{tag}.log"
    out = ROOT / "dist" / f"release-{tag[1:]}"
    # A completed tagged dry run can survive sleep or a failed network handoff.
    if not log.exists():
        with log.open("x") as stream:
            subprocess.run(["scripts/release.sh", tag, "--dry-run"], check=True,
                           stdout=stream, stderr=subprocess.STDOUT)
    image = asset(tag)
    files = (image, image + ".sha256", "appcast.xml", "notes.md", "commit", "previous")
    hashes = {name: digest(out / name) for name in files}
    manifest = "".join(f"{sha}  {name}\n" for name, sha in hashes.items())
    receipt = hashlib.sha256(manifest.encode()).hexdigest()
    require(log.read_text(errors="replace").endswith(f"Candidate {receipt} in {out}\n"),
            f"Build incomplete or changed. Inspect {log}")
    require((out / "commit").read_text().strip() == commit, "Build commit changed")
    if paused():
        return
    check_tag(tag, commit)
    current = releases()
    require(next_tag(current, refs) == tag and latest(current) == (out / "previous").read_text().strip(),
            "Release history changed")
    run("gh", "release", "create", tag, str(out / image), str(out / (image + ".sha256")), str(out / "appcast.xml"),
        "--draft", "--verify-tag", "--target", commit, "--title", "Toolbox " + tag[1:],
        "--notes-file", str(out / "notes.md"))
    drafts = [r for r in api("releases?per_page=100") if r["tag_name"] == tag and r["draft"]]
    require(len(drafts) == 1, "Cannot identify the new draft")
    draft = drafts[0]["id"]
    handoff = dict(tag=tag, commit=commit, sha256=hashes[image], appcast=hashes["appcast.xml"], draft=str(draft))
    staging = pending.with_suffix(".tmp")
    staging.write_text(json.dumps(handoff))
    staging.replace(pending)
    dispatch(pending)


def digest(path):
    with path.open("rb") as stream:
        result = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            result.update(chunk)
        return result.hexdigest()


def verify_files(folder, image, sha, appcast):
    require(digest(folder / "appcast.xml") == appcast, "Update feed differs from the Mac build")
    require(digest(folder / image) == sha and
            (folder / (image + ".sha256")).read_bytes() == f"{sha}  {image}\n".encode(),
            "Download or checksum differs from the Mac build")


def snapshot(record):
    # Download counts change as the workflow reads the draft.
    fields = ("id", "name", "tag_name", "target_commitish", "draft", "prerelease", "body")
    assets = sorted((a["id"], a["name"], a["digest"], a["state"]) for a in record["assets"])
    return tuple(record[key] for key in fields), assets


def publish(tag, commit, sha, appcast, draft):
    require(os.environ.get("GITHUB_ACTIONS") == "true" and os.environ.get("GITHUB_REF") == "refs/heads/main" and
            os.environ.get("GITHUB_REPOSITORY") == REPO and
            os.environ.get("GITHUB_ACTOR_ID") == str(OWNER_ID), "Publish only from the owner on main")
    require(all(re.fullmatch("[0-9a-f]{64}", value) for value in (sha, appcast)) and draft.isdecimal(), "Invalid handoff")
    check_tag(tag, commit)
    previous = latest(releases())
    require(version(tag) > version(previous), "A newer or equal release already exists")
    image = asset(tag)
    endpoint = f"releases/{draft}"
    record = api(endpoint)
    require(record["author"]["id"] == OWNER_ID and
            all(a["uploader"]["id"] == OWNER_ID for a in record["assets"]), "Unexpected uploader")
    require(record["draft"] and not record["prerelease"] and record["tag_name"] == tag
            and record["target_commitish"] == commit and record["name"] == "Toolbox " + tag[1:]
            and sorted(a["name"] for a in record["assets"]) == [image, image + ".sha256", "appcast.xml"],
            "Unexpected draft")
    with tempfile.TemporaryDirectory() as temp:
        folder = Path(temp)
        source = folder / "ReleaseNotes.swift"
        source.write_text(run("git", "show", f"{commit}:{NOTES}") + "\n")
        notes = run(".github/scripts/release-body.sh", str(source), tag[1:], previous[1:])
        require(record["body"].replace("\r\n", "\n").strip() == notes, "Unexpected release notes")
        for item in record["assets"]:
            with (folder / item["name"]).open("xb") as stream:
                subprocess.run(["gh", "api", f"repos/{REPO}/releases/assets/{item['id']}",
                                "-H", "Accept: application/octet-stream"], stdout=stream, check=True)
        verify_files(folder, image, sha, appcast)
        require(snapshot(api(endpoint)) == snapshot(record), "Draft changed during verification")
        require(api(f"git/ref/tags/{tag}")["object"]["sha"] == commit, "Tag moved during verification")
        result = api(endpoint, "-X", "PATCH", "-F", "draft=false", "-f", "make_latest=true")
        public = folder / "public"
        run("gh", "release", "download", tag, "--dir", str(public))
        verify_files(public, image, sha, appcast)
        require(api("releases/latest")["id"] == int(draft), "GitHub Latest differs")
        print(result["html_url"], sha)


if __name__ == "__main__":
    os.chdir(ROOT)
    if sys.argv[1:] == ["stage"]:
        stage()
    elif sys.argv[1:] == ["publish"]:
        publish(*(os.environ[k] for k in ("TAG", "COMMIT", "SHA256", "APPCAST", "DRAFT")))
    else:
        raise SystemExit("Expected stage or publish")
