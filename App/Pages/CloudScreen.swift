import SwiftUI

/// The cloud backup: connecting to a repository, what to do with a backup that is there already, and how it stands.
struct CloudScreen: View {
    /// Room for the brush of the page's art, which is as high as the first lines.
    static let besideCredit: CGFloat = 32
    let cloud: Cloud
    @State private var key: String?
    @State private var act = Act()

    var body: some View {
        Page(art: .decks) {
            TitleRow(title: "Cloud backup") {}
            VStack(alignment: .leading, spacing: 24) {
                switch cloud.stage {
                case nil: EmptyView()
                case .off(let address), .trust(let address, _): CloudConnect(cloud: cloud, key: key, address: address)
                case .choosing(let view, let found): CloudChoosing(cloud: cloud, name: view.name ?? "", found: found)
                case .on(let view): CloudOn(cloud: cloud, view: view, key: key)
                }
                if let trouble = cloud.trouble { Text(trouble).foregroundStyle(Color.ember) }
            }
            .padding(.horizontal, Screen.margin).padding(.top, 14)
        }
        .pageBar(BarLook())
        .task { await act.reading { key = try await cloud.key() } }
        .trouble(of: act)
    }
}

private struct CloudConnect: View {
    let cloud: Cloud, key: String?
    @State var address: String
    @State private var place: CloudView?

    var body: some View {
        Text("Keeps your cards, lists and decks the same on all your phones, in a git repository of your own. Your orders stay on this phone.").foregroundStyle(Color.quiet).padding(.trailing, CloudScreen.besideCredit)
        SheetField("1. A new, empty repository") {
            TextField("Address", text: $address, prompt: Text(verbatim: "github.com/you/cards").foregroundStyle(Color.quiet))
                .keyboardType(.URL).textContentType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done)
                .padding(.horizontal, 15).frame(height: 44).background(Color.field, in: .capsule)
            hint("GitHub, GitLab or any other git server with SSH. Make it private, unless everyone may see your cards and what you paid.")
        }
        SheetField("2. Give it this phone's key") {
            CloudKey(key: key, page: place?.keyPage)
            hint(place?.keyPage == nil ? "Add it to the repository's deploy keys, or to authorized_keys on your own server. It must be allowed to write." : "Paste it as a deploy key, and allow it to write.")
        }
        BigButton(title: cloud.busy ? "Connecting…" : "Connect") { Task { await cloud.connect(address) } }.disabled(place == nil || cloud.busy)
            .task(id: address) { place = await cloud.look(address) }
            .alert("Is this your server?", isPresented: .constant(stranger != nil), presenting: stranger) { print in
                Button("Cancel", role: .cancel) { cloud.dontTrust() }
                Button("Yes, connect") { Task { await cloud.connect(address, trusted: print) } }
            } message: { print in
                Text("\(place?.name.map { $0.split(separator: "/")[0] } ?? "It") shows this fingerprint:\n\(print)")
            }
    }

    private var stranger: String? { if case .trust(_, let print) = cloud.stage { print } else { nil } }
    private func hint(_ text: String) -> some View { Text(text).font(.geist(14)).foregroundStyle(Color.quiet).padding(.top, 8) }
}

/// This phone's key, to copy, and where to give it to the site.
private struct CloudKey: View {
    let key: String?, page: String?
    @State private var copied = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(key ?? " ").font(.system(size: 13, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 15).frame(maxWidth: .infinity, alignment: .leading).frame(height: 44).background(Color.field, in: .capsule)
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = key
                    copied = true
                } label: { Pill(title: copied ? "Copied" : "Copy", icon: copied ? .check : nil) }.disabled(key == nil)
                if let page = page.flatMap(URL.init) { Button { openURL(page) } label: { Pill(title: "Add it on \(page.host() ?? "the site")", icon: .out) } }
            }
        }
    }
}

private struct CloudChoosing: View {
    let cloud: Cloud, name: String, found: CloudStep?
    @State private var sure: CloudChoice?

    var body: some View {
        Text("There is a backup in \(name) already\(found.map { ", with \(contents($0))" } ?? ""). This phone has cards too.").foregroundStyle(Color.quiet).padding(.trailing, CloudScreen.besideCredit)
        VStack(spacing: 10) {
            option(.both, "Put them together", "Cards of the same order count once. Others are added up.")
            option(.cloud, "Use the backup", "It takes the place of what is on this phone.")
            option(.phone, "Use this phone", "It takes the place of what is in the backup.")
        }
        .disabled(cloud.busy).opacity(cloud.busy ? 0.5 : 1)
        .confirmationDialog(sure == .phone ? "Replace the backup?" : "Replace what is on this phone?", isPresented: Binding { sure != nil } set: { if !$0 { sure = nil } }, titleVisibility: .visible, presenting: sure) { choice in
            Button("Replace", role: .destructive) { Task { await cloud.choose(choice) } }
        } message: { choice in
            Text(choice == .phone ? "The repository's history still has it." : "A copy goes to the Files app first, under Fort Mox.")
        }
        if cloud.busy { Text("Working…").foregroundStyle(Color.quiet) }
        Disconnect(cloud: cloud)
            .task { if found == nil { await cloud.sync() } }
    }

    private func contents(_ found: CloudStep) -> String {
        [(found.cards, "card"), (found.decks, "deck"), (found.lists, "list")].filter { $0.0 > 0 }.map { Format.plural($0.0, $0.1) }.formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
    }

    private func option(_ choice: CloudChoice, _ title: String, _ what: String) -> some View {
        Button { if choice == .both { Task { await cloud.choose(choice) } } else { sure = choice } } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.geist(16, .medium))
                Text(what).font(.geist(14)).foregroundStyle(Color.quiet).multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.button, in: .rect(cornerRadius: 22)).contentShape(.rect)
        }
    }
}

private struct CloudOn: View {
    let cloud: Cloud, view: CloudView, key: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(view.name ?? "").font(.geist(17, .medium)).lineLimit(2)
            CloudStatus(cloud: cloud)
        }
        .padding(.trailing, CloudScreen.besideCredit)
        Text("Changes go there by themselves. If two phones change the same card, the last one counts.").foregroundStyle(Color.quiet)
        BigButton(title: cloud.busy ? "Backing up…" : "Back up now") { Task { await cloud.sync() } }.disabled(cloud.busy)
        SheetField("This phone's key") { CloudKey(key: key, page: view.keyPage) }
        Disconnect(cloud: cloud)
    }
}

private struct Disconnect: View {
    let cloud: Cloud
    @State private var asking = false

    var body: some View {
        Button { asking = true } label: { Pill(title: "Disconnect") }.disabled(cloud.busy)
            .confirmationDialog("Disconnect?", isPresented: $asking, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await cloud.leave() } }
            } message: { Text("Your cards stay, here and in the repository.") }
    }
}

/// "Backed up 3 minutes ago"
private struct CloudStatus: View {
    let cloud: Cloud
    var body: some View {
        TimelineView(.everyMinute) { now in
            Group {
                if cloud.busy { Text("Backing up…") } else if let last = cloud.last {
                    Text(now.date.timeIntervalSince(last) < 60 ? "Backed up just now" : "Backed up \(last.formatted(.relative(presentation: .numeric, unitsStyle: .wide).locale(Locale(identifier: "en_GB"))))")
                } else { Text("Not backed up yet") }
            }
            .foregroundStyle(Color.quiet)
        }
    }
}

/// On Home: how the cloud backup stands.
struct CloudRow: View {
    let cloud: Cloud
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button { navigator.push(.cloud) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Cloud backup").font(.geist(16, .medium))
                    switch cloud.stage {
                    case nil, .off, .trust: Text("Not set up").foregroundStyle(Color.quiet)
                    case .choosing: Text("Choose what to keep").foregroundStyle(Color.ember)
                    case .on: if cloud.trouble != nil { Text("Needs your attention").foregroundStyle(Color.ember) } else { CloudStatus(cloud: cloud) }
                    }
                }
                Spacer()
                Icon.back.view(18).foregroundStyle(Color.quiet).scaleEffect(x: -1)
            }
            .frame(height: 70).contentShape(.rect)
        }
        .padding(.horizontal, Screen.margin)
    }
}
