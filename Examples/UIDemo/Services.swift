import Jynx

/// Where the user may keep the list, besides on the device. Without IDs there is no such choice, and no
/// Storage button. "Keeping data in the user's account" in the README says how to get them.
@MainActor
let demoServices: [UserStoreService] = [
    // .google(clientID: "....apps.googleusercontent.com"),
    // .iCloud(container: "iCloud....", apiToken: "...", environment: .development),
]
