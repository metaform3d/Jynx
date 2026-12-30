// A user's document in the app's hidden folder in their Google Drive.
#if os(WASI)
import JavaScriptKit
import JynxCore

/// Signs in with Google's own script (Google Identity Services), for permission to use only the app's folder
/// (`drive.appdata`). That gives a token for an hour, and no way to renew it without the user.
/// It is kept in sessionStorage: until the tab is closed, and never sent anywhere but to Google.
@MainActor
final class GoogleDriveConnection: UserStoreConnection {
    private static let scope = "https://www.googleapis.com/auth/drive.appdata"
    private static let files = "https://www.googleapis.com/drive/v3/files"
    private static let uploads = "https://www.googleapis.com/upload/drive/v3/files"

    private let clientID: String
    private let name: String
    private var token: (text: String, expires: Double)?
    private var client: JSObject?
    private var callbacks: [JSClosure] = []
    private var done: (@MainActor (Result<Void, any Error>) -> Void)?

    init(clientID: String, document: String) {
        self.clientID = clientID
        name = document + ".json"
    }

    // MARK: Signing in

    private var rememberedKey: String { "jynx-google/" + clientID }
    private var now: Double { (JSObject.global.Date.function!.now!().number ?? 0) / 1000 }

    var isSignedIn: Bool { token.map { $0.expires > now } ?? false }

    func restore() async -> Bool {
        guard let parts = WebServices.remembered(rememberedKey)?.split(separator: " "), parts.count == 2,
              let expires = Double(parts[0]) else { return false }
        token = (String(parts[1]), expires)
        return isSignedIn
    }

    func prepare() async throws {
        guard client == nil else { return }
        try await WebServices.loadScript("https://accounts.google.com/gsi/client")
        guard let oauth2 = JSObject.global.google.accounts.oauth2.object else { throw UserStoreError.failed("Google's script didn't start") }
        let onToken = JSClosure { [weak self] args in
            let response = args.first ?? .undefined
            MainActor.assumeIsolated { self?.received(response) }
            return .undefined
        }
        let onError = JSClosure { [weak self] args in
            let type = args.first?.type.string
            MainActor.assumeIsolated {
                self?.finish(.failure(UserStoreError.failed(type == "popup_failed_to_open"
                    ? "The browser didn't let Google's window open. Allow pop-ups for this page and try again."
                    : "Google's window was closed before you had signed in.")))
            }
            return .undefined
        }
        callbacks = [onToken, onError]
        client = oauth2.initTokenClient!(WebServices.object([
            "client_id": clientID, "scope": Self.scope, "callback": onToken, "error_callback": onError,
        ])).object
    }

    func signIn(choosingAccount: Bool, _ done: @escaping @MainActor (Result<Void, any Error>) -> Void) {
        guard let client else { return done(.failure(UserStoreError.failed("Google's sign-in is still loading. Try again."))) }
        self.done = done
        // An empty prompt asks only what hasn't been answered before.
        _ = client.requestAccessToken!(WebServices.object(["prompt": choosingAccount ? "select_account" : ""]))
    }

    private func received(_ response: JSValue) {
        guard let text = response.access_token.string else {
            return finish(.failure(UserStoreError.failed("Google didn't sign you in (\(response.error.string ?? "no reason given")).")))
        }
        guard (response.scope.string ?? "").split(separator: " ").contains(where: { $0 == Self.scope }) else {
            return finish(.failure(UserStoreError.failed("The app needs your permission to keep its data in your Google Drive.")))
        }
        // It arrives as a number or as text. A minute less, so that it doesn't run out on the way.
        let seconds = response.expires_in.number ?? response.expires_in.string.flatMap(Double.init) ?? 3600
        let expires = now + seconds - 60
        token = (text, expires)
        WebServices.remember("\(expires) \(text)", as: rememberedKey)
        finish(.success(()))
    }

    private func finish(_ result: Result<Void, any Error>) {
        let done = done
        self.done = nil
        done?(result)
    }

    /// The token isn't revoked: that would take away the app's permission on the user's other devices too.
    func signOut() {
        token = nil
        WebServices.remember(nil, as: rememberedKey)
    }

    // MARK: The document

    private struct File: Decodable {
        var id: String
        var headRevisionId: String?
        var createdTime: String?
        var version: String { "\(id) \(headRevisionId ?? "")" }
    }

    private struct FileList: Decodable { var files: [File] }

    private struct Failure: Decodable {
        struct Reason: Decodable { var message: String }
        var error: Reason
    }

    func load() async throws -> (text: String, version: String)? {
        guard let file = try await find() else { return nil }
        // The version was read first: if the text is newer than that, saving finds out.
        return (try await send("GET", "\(Self.files)/\(file.id)?alt=media"), file.version)
    }

    func save(_ text: String, replacing version: String?) async throws {
        guard let version else { return try await create(text) }
        let id = String(version.prefix { $0 != " " })
        // Drive has no way to save only if a file is unchanged, so this leaves a moment in which it can change unseen.
        let current = try JSON.decode(File.self, from: await send("GET", "\(Self.files)/\(id)?fields=id,headRevisionId"))
        guard current.version == version else { throw UserStoreError.changedMeanwhile }
        _ = try await send("PATCH", "\(Self.uploads)/\(id)?uploadType=media", type: "application/json", body: text)
    }

    func delete() async throws {
        while let file = try await find() { _ = try await send("DELETE", "\(Self.files)/\(file.id)") }
    }

    private func create(_ text: String) async throws {
        let boundary = "jynx-" + String(UInt64.random(in: .min ... .max), radix: 36)
        let description = try JSON.write(.object(["name": .string(name), "parents": .array([.string("appDataFolder")])]))
        let part = "--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n"
        let made = try JSON.decode(File.self, from: await send(
            "POST", Self.uploads + "?uploadType=multipart&fields=id", type: "multipart/related; boundary=\(boundary)",
            body: "\(part)\(description)\r\n\(part)\(text)\r\n--\(boundary)--"))
        // Two devices can both have made one, as names needn't be unique. The first counts.
        if let first = try await find(), first.id != made.id {
            _ = try await send("DELETE", "\(Self.files)/\(made.id)")
            throw UserStoreError.changedMeanwhile
        }
    }

    private func find() async throws -> File? {
        let quoted = name.split(separator: "'", omittingEmptySubsequences: false).joined(separator: "\\'")
        let query = WebServices.escaped("name = '\(quoted)'")
        let list = try JSON.decode(FileList.self, from: await send(
            "GET", "\(Self.files)?spaces=appDataFolder&q=\(query)&fields=files(id,headRevisionId,createdTime)"))
        return list.files.min { ($0.createdTime ?? "", $0.id) < ($1.createdTime ?? "", $1.id) }
    }

    private func send(_ method: String, _ url: String, type: String? = nil, body: String? = nil) async throws -> String {
        guard isSignedIn, let token else { throw UserStoreError.notSignedIn }
        let response = try await WebServices.request(method, url, token: token.text, type: type, body: body)
        switch response.status {
        case 200..<300: return response.text
        case 401:
            signOut()
            throw UserStoreError.notSignedIn
        case 404: throw UserStoreError.changedMeanwhile  // deleted since it was found
        default:
            let reason = try? JSON.decode(Failure.self, from: response.text).error.message
            throw UserStoreError.failed(reason ?? "Google Drive answered with error \(response.status)")
        }
    }
}
#endif
