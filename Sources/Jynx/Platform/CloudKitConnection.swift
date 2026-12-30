// A user's document in the app's private database in their iCloud.
#if os(WASI)
import JavaScriptKit
import JynxCore
import JynxGPU

/// Uses Apple's own script (CloudKit JS), which signs in and renews its token with every answer. The token is
/// kept in sessionStorage, until the tab is closed. The document is one record of type
/// `JynxUserStore` with its text in the field `text`, so it can't be over 1 MB.
@MainActor
final class CloudKitConnection: UserStoreConnection {
    private static let recordType = "JynxUserStore"

    private let containerID: String
    private let apiToken: String
    private let environment: String
    private let recordName: String
    private var container: JSObject?
    private(set) var isSignedIn = false
    private var callbacks: [JSClosure] = []
    private var done: (@MainActor (Result<Void, any Error>) -> Void)?
    /// Where Apple's script puts its buttons, out of sight. It signs in only through them.
    private let signInID = "jynx-apple-sign-in", signOutID = "jynx-apple-sign-out"

    init(container: String, apiToken: String, environment: String, document: String) {
        containerID = container
        self.apiToken = apiToken
        self.environment = environment
        recordName = document
    }

    // MARK: Signing in

    private var rememberedKey: String { "jynx-icloud/\(containerID)/\(environment)" }

    func restore() async -> Bool {
        guard WebServices.remembered(rememberedKey) != nil else { return false }
        try? await prepare()
        return isSignedIn
    }

    func prepare() async throws {
        guard container == nil else { return }
        try await WebServices.loadScript("https://cdn.apple-cloudkit.com/ck/2/cloudkit.js")
        guard let cloudKit = JSObject.global.CloudKit.object else { throw UserStoreError.failed("Apple's script didn't start") }
        for id in [signInID, signOutID] where JSObject.global.document.getElementById(id).object == nil {
            guard let element = JSObject.global.document.createElement("div").object else { continue }
            element.id = .string(id)
            _ = element.setAttribute!("style", "display: none")
            _ = JSObject.global.document.body.appendChild(element)
        }
        let key = rememberedKey
        let putToken = JSClosure { args in
            let token = args.count > 1 ? args[1].string : nil
            MainActor.assumeIsolated { WebServices.remember(token, as: key) }
            return .undefined
        }
        let getToken = JSClosure { _ in
            let token = MainActor.assumeIsolated { WebServices.remembered(key) }
            return token.map { .string($0) } ?? .null
        }
        callbacks += [putToken, getToken]
        let auth = WebServices.object([
            "apiToken": apiToken, "persist": true,
            "signInButton": WebServices.object(["id": signInID]), "signOutButton": WebServices.object(["id": signOutID]),
        ])
        let containers = JSObject.global.Array.function!.new()
        containers[0] = .object(WebServices.object(["containerIdentifier": containerID, "apiTokenAuth": auth, "environment": environment]))
        _ = cloudKit.configure!(WebServices.object([
            "containers": containers,
            "services": WebServices.object(["authTokenStore": WebServices.object(["putToken": putToken, "getToken": getToken])]),
        ]))
        guard let container = cloudKit.getDefaultContainer!().object else { throw UserStoreError.failed("Apple's script has no container") }
        let user = try await answer(container.setUpAuth!())
        isSignedIn = user.object != nil
        self.container = container
        if !isSignedIn { watchSignIn() }
    }

    func signIn(choosingAccount: Bool, _ done: @escaping @MainActor (Result<Void, any Error>) -> Void) {
        let button: JSValue = JSObject.global.document.getElementById(signInID).firstElementChild
        guard let object = button.object, button.onclick.function != nil else {
            return done(.failure(UserStoreError.failed("Apple's sign-in is still loading. Try again.")))
        }
        self.done = done
        // The button works once, but the user may close Apple's window, which nobody is told of, and click again.
        let onClick: JSValue = button.onclick
        _ = object.click!()
        object.onclick = onClick
    }

    func signOut() {
        WebServices.remember(nil, as: rememberedKey)
        guard isSignedIn, let container else { return }
        isSignedIn = false
        _ = container.signOut!()
        offerSignIn()
    }

    /// After having been signed in: the script gets its button ready only when it is set up again.
    private func offerSignIn() {
        guard let container else { return }
        watchSignIn()
        let ignore = JSClosure { _ in .undefined }
        callbacks.append(ignore)
        _ = container.setUpAuth!().then(ignore, ignore)
    }

    private func watchSignIn() {
        guard let container else { return }
        let onSignIn = JSClosure { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSignedIn = true
                self?.finish(.success(()))
            }
            return .undefined
        }
        // Another click tries again.
        let onError = JSClosure { [weak self] args in
            let reason = args.first?.reason.string
            MainActor.assumeIsolated {
                self?.finish(.failure(UserStoreError.failed("Apple didn't sign you in (\(reason ?? "no reason given")).")))
                self?.watchSignIn()
            }
            return .undefined
        }
        callbacks += [onSignIn, onError]
        _ = container.whenUserSignsIn!().then(onSignIn, onError)
    }

    private func finish(_ result: Result<Void, any Error>) {
        let done = done
        self.done = nil
        done?(result)
    }

    // MARK: The document

    func load() async throws -> (text: String, version: String)? {
        let records: JSValue
        do { records = try await use("fetchRecords", recordName.jsValue) } catch Failure.notFound { return nil }
        let record = records[0]
        guard let text = record.fields.text.value.string, let tag = record.recordChangeTag.string else {
            throw UserStoreError.failed("iCloud's answer can't be read")
        }
        return (text, tag)
    }

    /// Without a version it makes the record, which fails if there is one. With one, it fails if it has changed.
    func save(_ text: String, replacing version: String?) async throws {
        let record = WebServices.object([
            "recordType": Self.recordType, "recordName": recordName,
            "fields": WebServices.object(["text": WebServices.object(["value": text])]),
        ])
        if let version { record["recordChangeTag"] = .string(version) }
        do { _ = try await use("saveRecords", .object(record)) } catch Failure.notFound { throw UserStoreError.changedMeanwhile }
    }

    func delete() async throws {
        do { _ = try await use("deleteRecords", recordName.jsValue) } catch Failure.notFound {}
    }

    private enum Failure: Error { case notFound }

    /// Calls a method of the private database, and returns the records it answers with.
    private func use(_ method: String, _ argument: JSValue) async throws -> JSValue {
        guard isSignedIn, let database = container?.privateCloudDatabase.object else { throw UserStoreError.notSignedIn }
        let response = try await answer(database[dynamicMember: method].function!(this: database, argument))
        if response.hasErrors.boolean == true { throw error(response.errors[0]) }
        return response.records
    }

    /// Waits for one of the script's promises, which may not be the browser's own kind.
    private func answer(_ promise: JSValue) async throws -> JSValue {
        do {
            return try await awaitThenable(promise)
        } catch let failure as JSException {
            throw error(failure.thrownValue)
        }
    }

    private func error(_ value: JSValue) -> any Error {
        switch value.ckErrorCode.string {
        case "NOT_FOUND", "UNKNOWN_ITEM": return Failure.notFound
        case "CONFLICT", "EXISTS": return UserStoreError.changedMeanwhile
        case "AUTHENTICATION_REQUIRED", "AUTHENTICATION_FAILED", "NOT_AUTHENTICATED":
            if isSignedIn {
                isSignedIn = false
                offerSignIn()
            }
            return UserStoreError.notSignedIn
        case "NETWORK_ERROR": return UserStoreError.failed("no connection")
        case let code: return UserStoreError.failed(value.reason.string ?? code ?? "iCloud answered with an error")
        }
    }
}
#endif
