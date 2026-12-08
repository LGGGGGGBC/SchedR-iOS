import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: CourseStore
    @State private var showLogin = false
    @State private var checkedLaunch = false

    var body: some View {
        TabView {
            AgendaView()
                .tabItem { Label("日程", systemImage: "sun.max") }
            ScheduleView()
                .tabItem { Label("课表", systemImage: "calendar") }
            CampusView()
                .tabItem { Label("校园", systemImage: "square.grid.2x2") }
            SettingsView()
                .tabItem { Label("我的", systemImage: "person") }
        }
        .fullScreenCover(isPresented: $showLogin) {
            LoginView(onFinished: { showLogin = false })
                .environmentObject(store)
        }
        .onAppear {
            guard !checkedLaunch else { return }
            checkedLaunch = true
            if store.courses.isEmpty && !store.loggedIn {
                showLogin = true
            }
        }
    }
}

@main
struct SchedRApp: App {
    @StateObject private var store = CourseStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Color(red: 0.30, green: 0.51, blue: 0.92))
        }
    }
}
