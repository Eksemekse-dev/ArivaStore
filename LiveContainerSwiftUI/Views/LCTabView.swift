//
//  TabView.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/21.
//

import Foundation
import SwiftUI

struct LCTabView: View {
    @State var errorShow = false
    @State var crashReportShow = false
    @State var errorInfo = ""
    
    @EnvironmentObject var sharedModel : SharedModel
    @EnvironmentObject var sceneDelegate: SceneDelegate
    @State var shouldToggleMainWindowOpen = false
    @Environment(\.scenePhase) var scenePhase
    @StateObject var downloadHelper = DownloadHelper()

    let pub = NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)
    
    @StateObject private var arivaModel = ArivaModel()
    @AppStorage("arivaOnboardingDone") private var arivaOnboardingDone = false

    /// Ustawienia, tweaki i źródła LC otwierają się nad zakładką „Aplikacje LC”.
    private static let sheetTabs: [LCTabIdentifier] = [.settings, .tweaks, .sources]

    private var tabSelection: Binding<LCTabIdentifier> {
        Binding(
            get: { Self.sheetTabs.contains(sharedModel.selectedTab) ? .apps : sharedModel.selectedTab },
            set: { sharedModel.selectedTab = $0 })
    }

    private var tabs: some View {
        TabView(selection: tabSelection) {
            if #available(iOS 16.0, *) {
                ArivaStoreView()
                    .toolbar(.hidden, for: .tabBar)
                    .tag(LCTabIdentifier.ariva)
                ArivaLibraryView()
                    .toolbar(.hidden, for: .tabBar)
                    .tag(LCTabIdentifier.install)
                // Lista silnika LiveContainer: instalacja, kontenery i opcje aplikacji.
                LCAppListView()
                    .safeAreaInset(edge: .bottom, spacing: 0) { ArivaTabBar() }
                    .toolbar(.hidden, for: .tabBar)
                    .tag(LCTabIdentifier.apps)
                ArivaJITView()
                    .toolbar(.hidden, for: .tabBar)
                    .tag(LCTabIdentifier.jit)
                ArivaSettingsView()
                    .toolbar(.hidden, for: .tabBar)
                    .tag(LCTabIdentifier.arivaMore)
            } else {
                LCAppListView()
                    .tabItem { Label("Aplikacje LC", systemImage: "square.stack.3d.up.fill") }
                    .tag(LCTabIdentifier.apps)
            }
        }
        .sheet(isPresented: Binding(
            get: { Self.sheetTabs.contains(sharedModel.selectedTab) },
            set: { if !$0 && Self.sheetTabs.contains(sharedModel.selectedTab) { sharedModel.selectedTab = .apps } })
        ) {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button("Gotowe") { sharedModel.selectedTab = .apps }
                        .padding()
                }
                switch sharedModel.selectedTab {
                case .tweaks: LCTweaksView()
                case .sources: LCSourcesView()
                default: LCSettingsView()
                }
            }
            .environmentObject(sharedModel)
            .environmentObject(sceneDelegate)
            .environmentObject(downloadHelper)
        }
    }

    @ViewBuilder
    private var arivaTabs: some View {
        if #available(iOS 16.0, *) {
            Group {
                // Link lub plik otwierający aplikację ma pierwszeństwo przed konfiguracją.
                if arivaOnboardingDone || sharedModel.deepLink != nil {
                    tabs
                } else {
                    ArivaOnboardingView()
                }
            }
                .modifier(ArivaOverlays())
                .environmentObject(arivaModel)
                .tint(arivaModel.accentColor)
                .preferredColorScheme(arivaModel.preferredColorScheme)
                .onAppear {
                    arivaModel.handoffToLiveContainer = { [weak sharedModel] url in
                        guard let sharedModel else { return }
                        sharedModel.returnToArivaLibraryAfterInstall = true
                        sharedModel.selectedTab = .apps
                        sharedModel.deepLink = url
                    }
                }
        } else {
            tabs
        }
    }

    var body: some View {
        arivaTabs
        .downloadAlert(helper: downloadHelper)
        .environmentObject(downloadHelper)
        .alert("lc.common.error".loc, isPresented: $errorShow){
            Button("lc.common.ok".loc, action: {
            })
            Button("lc.common.copy".loc, action: {
                copyError()
            })
        } message: {
            Text(errorInfo)
        }
        .sheet(isPresented: $crashReportShow) {
            NavigationView {
                ScrollView {
                    Text(errorInfo)
                        .font(.system(size: 12).monospaced())
                        .fixedSize(horizontal: false, vertical: false)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if #available(iOS 16.0, *) {
                            if let log = UserDefaults.lcShared().url(forKey: "LC32BitTranslationLayerLogFile") {
                                ShareLink(item: log)
                            } else {
                                ShareLink(item: errorInfo)
                            }
                        } else {
                            Button("lc.common.copy".loc) {
                                copyError()
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("lc.common.ok".loc, action: {
                            crashReportShow = false
                        })
                    }
                }
                .navigationTitle("lc.common.error".loc)
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .task {
            // Start w Sklepie, chyba że aplikację otworzył link lub plik.
            if #available(iOS 16.0, *), sharedModel.selectedTab == .apps, sharedModel.deepLink == nil {
                sharedModel.selectedTab = .ariva
            }
            closeDuplicatedWindow()
            checkLastLaunchError()
            checkTeamId()
            checkAndSaveBundleId()
            checkGetTaskAllow()
            checkPrivateContainerBookmark()
        }
        .onReceive(pub) { out in
            if let scene1 = sceneDelegate.window?.windowScene, let scene2 = out.object as? UIWindowScene, scene1 == scene2 {
                if shouldToggleMainWindowOpen {
                    DataManager.shared.model.mainWindowOpened = false
                }
            }
        }
        .onOpenURL { url in
            dispatchURL(url: url)
        }
    }
    
    func dispatchURL(url: URL) {
        ArivaLaunchLog.add("link: \(url.host ?? "file") \(url.query ?? "")")
        // Prośba o JIT od biblioteki ArivaJIT z zainstalowanej aplikacji.
        if url.scheme?.lowercased() == "arivajit" {
            if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "bundle-id" })?.value {
                arivaModel.jitRequested(bundleID: id)
            }
            return
        }
        repeat {
            if url.isFileURL {
                sharedModel.selectedTab = .apps
                break
            }
            if url.scheme?.lowercased() == "sidestore" {
                sharedModel.selectedTab = .apps
                break
            }
            
            guard let host = url.host?.lowercased() else {
                return
            }
            
            switch host {
            case "livecontainer-launch", "install", "open-web-page", "open-url":
                sharedModel.selectedTab = .apps
            case "ariva-refresh":
                // Akcja Skrótów „Odśwież wszystkie apki”.
                sharedModel.selectedTab = .ariva
                arivaModel.refreshAll()
                return
            case "certificate":
                sharedModel.selectedTab = .settings
            case "source":
                sharedModel.selectedTab = .sources
            default:
                return
            }
            
        } while(false)

        sharedModel.deepLink = url
    }
    
    func closeDuplicatedWindow() {
        if let session = sceneDelegate.window?.windowScene?.session, DataManager.shared.model.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { e in
                print(e)
            }
        } else {
            shouldToggleMainWindowOpen = true
        }
        DataManager.shared.model.mainWindowOpened = true
    }
    
    func checkLastLaunchError() {
        var errorStr = UserDefaults.standard.string(forKey: "error")
        
        if errorStr == nil && UserDefaults.standard.bool(forKey: "SigningInProgress") {
            errorStr = "lc.signer.crashDuringSignErr".loc
            UserDefaults.standard.removeObject(forKey: "SigningInProgress")
        }
        
        guard let errorStr else {
            return
        }
        UserDefaults.standard.removeObject(forKey: "error")
        errorInfo = errorStr
        crashReportShow = true
    }
    
    func copyError() {
        UIPasteboard.general.string = errorInfo
    }
    
    func checkTeamId() {
        if let certificateTeamId = UserDefaults.standard.string(forKey: "LCCertificateTeamId") {
            if DataManager.shared.model.multiLCStatus != 2 {
                return
            }
            
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return
            }
            if certificateTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
            return
        }
        
        guard let currentTeamId = LCSharedUtils.teamIdentifier() else {
            print("Failed to determine team id.")
            return
        }
        
        if DataManager.shared.model.multiLCStatus == 2 {
            guard let primaryLCTeamId = Bundle.main.infoDictionary?["PrimaryLiveContainerTeamId"] as? String else {
                print("Unable to find PrimaryLiveContainerTeamId")
                return
            }
            if currentTeamId != primaryLCTeamId {
                errorInfo = "lc.settings.multiLC.teamIdMismatch".loc
                errorShow = true
                return
            }
        }
        UserDefaults.standard.set(currentTeamId, forKey: "LCCertificateTeamId")
    }
    
    func checkAndSaveBundleId() {
        if DataManager.shared.model.multiLCStatus == 2 {
            let scheme = UserDefaults.lcAppUrlScheme() ?? ""
            LCUtils.appGroupUserDefault.set(Bundle.main.bundleIdentifier, forKey: "LCBundleID.\(scheme)")
        }
        
        if UserDefaults.standard.bool(forKey: "LCBundleIdChecked") {
            return
        }
        
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "application-identifier" as CFString, nil), let appIdentifier = value.takeRetainedValue() as? String else {
            errorInfo = "Unable to determine application-identifier"
            errorShow = true
            return
        }
        
        guard let bundleId = Bundle.main.bundleIdentifier else {
            return
        }
        
        var correctBundleId = ""
        if appIdentifier.count > 11 {
            let startIndex = appIdentifier.index(appIdentifier.startIndex, offsetBy: 11)
            correctBundleId = String(appIdentifier[startIndex...])
        }
        
        if(bundleId != correctBundleId) {
            errorInfo = "lc.settings.bundleIdMismatch %@ %@".localizeWithFormat(bundleId, correctBundleId)
            errorShow = true
        }
        UserDefaults.standard.set(true, forKey: "LCBundleIdChecked")
    }
    
    func checkGetTaskAllow() {
        let task = SecTaskCreateFromSelf(nil)
        guard let value = SecTaskCopyValueForEntitlement(task, "get-task-allow" as CFString, nil), (value.takeRetainedValue() as? NSNumber)?.boolValue ?? false else {
            errorInfo = "lc.settings.notDevCert".loc
            errorShow = true
            return
        }
    }
    
    func checkPrivateContainerBookmark() {
        if sharedModel.multiLCStatus == 2 {
            return
        }
        if LCUtils.appGroupUserDefault.object(forKey: "LCLaunchExtensionPrivateDocBookmark") != nil {
            return
        }
        
        guard let bookmark = LCUtils.bookmark(for: LCPath.docPath) else {
            errorInfo = "Failed to create bookmark for Documents folder?"
            errorShow = true
            return
        }
        LCUtils.appGroupUserDefault.set(bookmark, forKey: "LCLaunchExtensionPrivateDocBookmark")
    }
}
