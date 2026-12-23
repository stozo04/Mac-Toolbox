import SwiftUI

struct MeetingCalendarView: View {
    @Environment(MeetingModel.self) private var model
    @State private var selected: MeetingInvite?
    var body: some View {
        @Bindable var store = model.library
        let calendar = model.calendar
        HStack(alignment: .top, spacing: 14) {
            MeetingPanel {
                HStack {
                    MeetingLabel("Next 48 hours", "calendar")
                    Spacer()
                    if calendar.busy {
                        ProgressView().controlSize(.small)
                        if let task = model.connectingCalendar { Button("Cancel") { task.cancel() } }
                    } else if store.settings.calendarID != nil {
                        Button("Refresh") { Task { await model.refreshIfNeeded(force: true) } }
                    }
                }
                if let error = calendar.error { Text(error).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true) }
                if calendar.events.isEmpty {
                    VStack(spacing: 11) {
                        Spacer()
                        Image(systemName: "calendar.badge.clock").font(.system(size: 32)).foregroundStyle(Theme.info)
                        Text(store.settings.calendarID == nil ? "Plan ahead with Google Calendar" : "No upcoming meetings").font(.headline)
                        Text("Choose a calendar to fill in the title and guest list before your meeting. Only you can start transcription.")
                            .meetingHint().multilineTextAlignment(.center).frame(maxWidth: 315)
                        Spacer()
                    }.frame(maxWidth: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 9) {
                            ForEach(calendar.events) { item in
                                Button {
                                    selected = item
                                } label: {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack {
                                            Text(item.title).font(.headline).lineLimit(2)
                                            Spacer()
                                            if item.id == model.invite?.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.info) }
                                        }
                                        Text(item.time).foregroundStyle(.secondary)
                                        Text(item.guests.joined(separator: ", ")).lineLimit(1).foregroundStyle(.secondary)
                                    }
                                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(item.id == selected?.id ? Theme.info.opacity(0.15) : Theme.inset.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                if let date = calendar.updated { Text("Updated " + date.formatted(date: .omitted, time: .shortened)).meetingHint() }
            }
            ScrollView {
                VStack(spacing: 14) {
                    if let event = selected ?? model.invite {
                        MeetingPanel {
                            MeetingInviteDetails(event: event)
                            HStack {
                                Button("Use this meeting") {
                                    model.select(event)
                                    model.tab = .current
                                }.buttonStyle(.borderedProminent)
                                if model.invite != nil {
                                    Button("Remove from draft") { model.select(nil); selected = nil }
                                }
                            }.disabled(model.running || model.finished || calendar.busy)
                        }
                    }
                    MeetingPanel {
                        HStack {
                            MeetingLabel("Google Calendar", "calendar.badge.plus")
                            Spacer()
                            if store.settings.calendarID != nil {
                                DisconnectButton { Task { await model.chooseCalendar(nil); selected = nil } }
                            }
                        }
                        if store.settings.calendarID == nil {
                            Text("If your Google account is already in Apple Calendar, select it here. macOS asks for full Calendar access. Toolbox only reads events.").meetingHint()
                            Button("Choose a Mac calendar…") { Task { await calendar.loadChoices() } }
                            ForEach(calendar.calendars) { option in
                                Button(option.title) { Task { await model.chooseCalendar(option.id) } }.buttonStyle(.borderless)
                            }
                            Divider()
                            Text("Or connect directly using your Google desktop OAuth client JSON. Toolbox asks for read-only access to events on the primary calendar.").meetingHint()
                            Button("Connect Google Calendar…") {
                                if let url = MeetingChoose.file("Choose Google desktop client JSON", types: [.json]) { model.connectCalendar(url) }
                            }
                        } else {
                            MeetingCalendarStatus(direct: store.settings.calendarID == MeetingCalendar.direct,
                                                  busy: calendar.busy, failed: calendar.error != nil, updated: calendar.updated)
                            Toggle("Fill in the next meeting", isOn: $store.settings.autofill).toggleStyle(ToolboxSwitchStyle())
                            Text("Only when one event is in progress or starts within 10 minutes. Your edits take priority.").meetingHint()
                            Toggle("Save invite details in history", isOn: $store.settings.includeInvite).toggleStyle(ToolboxSwitchStyle())
                        }
                    }.disabled(calendar.busy || model.running)
                }
            }.scrollBounceBehavior(.basedOnSize)
        }
        .onChange(of: calendar.events) { _, events in selected = events.first { $0.id == selected?.id } }
    }
}

struct MeetingCalendarStatus: View {
    let direct: Bool
    let busy: Bool
    let failed: Bool
    let updated: Date?

    var body: some View {
        if failed {
            Label("Calendar unavailable", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.error)
        } else if busy || updated == nil {
            Label(busy ? "Refreshing calendar…" : "Waiting for first sync", systemImage: "clock").foregroundStyle(.secondary)
        } else {
            SuccessLabel(direct ? "Primary calendar · Read only" : "Synced on Mac · Read only")
        }
    }
}

struct MeetingInviteDetails: View {
    let event: MeetingInvite
    var body: some View {
        MeetingLabel(event.title, "calendar")
        Text(event.time).foregroundStyle(.secondary)
        if let organizer = event.organizer { Text("Organized by " + organizer).textSelection(.enabled) }
        if !event.guests.isEmpty { Label(event.guests.joined(separator: ", "), systemImage: "person.2").textSelection(.enabled) }
        if let place = event.place { Label(place, systemImage: "mappin").textSelection(.enabled) }
        if let agenda = event.agenda { Text(agenda).textSelection(.enabled).lineLimit(10) }
        Text("Guests are invitees. Speaker numbers come from audio only.").meetingHint()
    }
}
