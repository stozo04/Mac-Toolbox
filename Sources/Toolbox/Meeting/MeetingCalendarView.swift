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
                if let error = calendar.error, calendar.recovery == nil {
                    Text(error).foregroundStyle(Theme.error).fixedSize(horizontal: false, vertical: true)
                }
                if let recovery = calendar.recovery {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "calendar.badge.exclamationmark").font(.system(size: 32)).foregroundStyle(Theme.caution)
                        Text(recovery == .choose ? "Calendar unavailable" : "Calendar access needed").font(.headline)
                        Text(calendar.error ?? recovery.message).meetingHint().multilineTextAlignment(.center).frame(maxWidth: 340)
                        switch recovery {
                        case .settings:
                            Button("Open Calendar Privacy…") { SystemSettingsLink.open("Privacy_Calendars") }
                        case .request, .choose:
                            if store.settings.calendarID != nil {
                                Button(recovery == .request ? "Allow Calendar Access…" : "Choose Another Calendar…") {
                                    Task { await model.recoverCalendar() }
                                }.disabled(calendar.busy || model.running)
                            }
                        case .restricted: EmptyView()
                        }
                        Spacer()
                    }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                } else if calendar.events.isEmpty {
                    VStack(spacing: 11) {
                        Spacer()
                        Image(systemName: "calendar.badge.clock").font(.system(size: 32)).foregroundStyle(Theme.info)
                        Text(store.settings.calendarID == nil ? "See your next meeting here" : calendar.error == nil ? "No upcoming meetings" : "Check calendar access").font(.headline)
                        Text("Choose one calendar to see its upcoming events. Only you can start a meeting.")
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
                                            if !model.finished && item.id == model.invite?.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.info) }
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
                    if let event = selected ?? (model.finished ? nil : model.invite) {
                        MeetingPanel {
                            MeetingInviteDetails(event: event)
                            HStack {
                                Button("Use this meeting") {
                                    model.useCalendarEvent(event)
                                }.buttonStyle(.borderedProminent).disabled(!model.canUseCalendarEvent)
                                if !model.finished && model.invite != nil {
                                    Button("Remove from draft") { model.select(nil); selected = nil }
                                        .disabled(model.running || calendar.busy)
                                }
                            }
                        }
                    }
                    MeetingPanel {
                        HStack {
                            MeetingLabel("Calendar", "calendar.badge.plus")
                            Spacer()
                            if store.settings.calendarID != nil {
                                DisconnectButton { Task { await model.chooseCalendar(nil); selected = nil } }
                            }
                        }
                        if store.settings.calendarID == nil {
                            MeetingCalendarSetup()
                        } else {
                            MeetingCalendarStatus(direct: store.settings.calendarID == MeetingCalendar.direct,
                                                  busy: calendar.busy, failed: calendar.error != nil, updated: calendar.updated)
                            Toggle("Fill in the next meeting", isOn: $store.settings.autofill).toggleStyle(ToolboxSwitchStyle())
                            Text("Current suggests one meeting in progress or starting within 10 minutes. It skips events you’ve finished and keeps edited titles.").meetingHint()
                            Toggle("Save invite details in history", isOn: $store.settings.includeInvite).toggleStyle(ToolboxSwitchStyle())
                        }
                    }.disabled(calendar.busy || model.running)
                }
            }.scrollBounceBehavior(.basedOnSize)
        }
        .onChange(of: calendar.events) { _, events in selected = events.first { $0.id == selected?.id } }
    }
}

private struct MeetingCalendarSetup: View {
    @Environment(MeetingModel.self) private var model

    var body: some View {
        let calendar = model.calendar
        VStack(alignment: .leading, spacing: 10) {
            Text("Already using Google or another account in Apple Calendar?").fontWeight(.medium)
            Text("macOS asks for full Calendar access. Toolbox only reads events from the calendar you choose.").meetingHint()
            if calendar.recovery != .restricted && calendar.recovery != .settings {
                Button(calendar.checkedCalendars ? "Refresh calendars" : "Choose a synced calendar…") {
                    Task { await calendar.loadChoices() }
                }.buttonStyle(.borderedProminent)
            }
            if calendar.checkedCalendars && calendar.calendars.isEmpty {
                Text("No calendars found on this Mac. Add an account below, then refresh.").meetingHint()
            }
            ForEach(calendar.calendars) { option in
                Button {
                    Task { await model.chooseCalendar(option.id) }
                } label: {
                    Label { Text(verbatim: option.title).multilineTextAlignment(.leading) } icon: { Image(systemName: "calendar") }
                }.buttonStyle(.borderless)
            }
            Divider()
            Text("Add Google Calendar").fontWeight(.medium)
            Text("In Internet Accounts, choose Add Account → Google and turn on Calendars. Return here to choose your calendar.").meetingHint()
            Button("Open Internet Accounts…") { calendar.openAccounts() }
            Divider()
            DisclosureGroup("Advanced · Google OAuth") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Use your own Google desktop client to sign in for read-only access to events on your primary calendar.").meetingHint()
                    Button("Import client JSON…") {
                        if let url = MeetingChoose.file("Choose Google desktop client JSON", types: [.json]) { model.connectCalendar(url) }
                    }
                }.padding(.top, 5)
            }
        }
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
