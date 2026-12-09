import SwiftUI

enum ChromatikSettingsDestination {
    case restore, legacy
}

struct ChromatikSettings: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var appearance: ChromatikAppearance
    let onOpen: (ChromatikSettingsDestination) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        ForEach(ChromatikAppearance.allCases) { choice in
                            HStack(spacing: 9) {
                                themeSwatches(choice)
                                Text(choice.rawValue)
                            }
                            .tag(choice)
                        }
                    }
                    .pickerStyle(.inline)
                }
                .listRowBackground(appearance.palette.panel)

                Section("Customization") {
                    Button { onOpen(.restore) } label: {
                        Label("Backup & Restore", systemImage: "clock.arrow.circlepath")
                    }
                    Button { onOpen(.legacy) } label: {
                        Label("Erosion Customization", systemImage: "gearshape.2")
                    }
                }
                .listRowBackground(appearance.palette.panel)

                Section("About") {
                    AppInfoCell(build: build)
                    NavigationLink("Acknowledgements") { AcknowledgementsView() }
                    NavigationLink("Erosion Credits") { upstreamCredits }
                }
                .listRowBackground(appearance.palette.panel)
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .chromatikWorkspace()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func themeSwatches(_ choice: ChromatikAppearance) -> some View {
        let colors = [choice.palette.accent, choice.palette.highlight, choice.palette.signal]
        return HStack(spacing: 2) {
            ForEach(colors.indices, id: \.self) { index in
                Rectangle().fill(colors[index]).frame(width: 5, height: 13)
            }
        }
        .accessibilityHidden(true)
    }

    private var upstreamCredits: some View {
        List {
            LinkCreditCell(image: Image("lunginspector"), name: "lunginspector", description: "Primary developer and maintainer.", url: "https://github.com/lunginspector")
            LinkCreditCell(image: Image("skadz108"), name: "Skadz", description: "Project maintainer and developer.", url: "https://github.com/skadz108")
            LinkCreditCell(image: Image("forcequit"), name: "forcequit", description: "worse_query and container enumeration.", url: "https://github.com/forcequitOS")
            LinkCreditCell(image: Image("0xjohnny"), name: "0xjohnny", description: "worse_query.", url: "https://github.com/0xjohnnydev")
            LinkCreditCell(image: Image("rooootdev"), name: "rooootdev", description: "Backend components.", url: "https://github.com/rooootdev")
            LinkCreditCell(image: Image("neonmodder123"), name: "neonmodder123", description: "WebView respring method.", url: "https://github.com/neonmodder123")
        }
        .navigationTitle("Erosion Credits")
        .chromatikWorkspace()
    }
}

struct ChromatikLegacyWorkspace: View {
    @State private var initialized = false
    @State private var usesDefaultGroup = false
    @AppStorage("ogMachineName") private var originalMachine = ""
    let onDone: () -> Void

    private var available: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        isSupported()
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Erosion Customization")
                    .font(.headline)
                Spacer()
                Button("Done", action: onDone)
            }
            .padding()
            Divider()
            if available && initialized {
                if usesDefaultGroup {
                    Label("Erosion is using its default app group. Device operations may be unavailable with this signing configuration.", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                }
                TabView {
                    Tab("Overview", systemImage: "info.circle") { ContentView() }
                    Tab("Tweaks", systemImage: "paintbrush") { TweaksView() }
                    Tab("File Browser", systemImage: "folder") { FMRootView() }
                }
            } else if available {
                ProgressView("Opening Erosion")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Device customization unavailable", systemImage: "iphone.slash",
                    description: Text("This workspace requires a supported physical iPhone or iPad.")
                )
            }
        }
        .task {
            guard available, !initialized else { return }
            if originalMachine.isEmpty { originalMachine = machineName() }
            group = wq.getAppGroup()
            usesDefaultGroup = group == "group.com.jbdotparty.Erosion.WQ"
            initialized = true
        }
    }
}
