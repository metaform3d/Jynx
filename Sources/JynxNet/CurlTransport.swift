// Requests in native builds, with libcurl.
#if !os(WASI)
import CJynxCurl
import JynxCore
import Synchronization

struct CurlTransport: Transport {
    func send(_ request: Request) async throws -> Response {
        let transfer = Transfer(request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.continuation = continuation
                CurlLoop.shared.post(.start(transfer))
            }
        } onCancel: {
            CurlLoop.shared.post(.cancel(transfer))
        }
    }
}

/// The thread that all transfers run on. It sleeps while there is nothing to do.
private final class CurlLoop: Sendable {
    enum Command {
        case start(Transfer)
        /// Can come before the transfer's start.
        case cancel(Transfer)
        case stop
    }

    static let shared = CurlLoop()

    /// Only for the thread, except to wake it up.
    private nonisolated(unsafe) let multi: UnsafeMutableRawPointer
    private let commands = Mutex<[Command]>([])
    private let thread = Mutex(pthread_t())

    private init() {
        curl_global_init(Int(CURL_GLOBAL_ALL))
        guard let multi = curl_multi_init() else { fatalError("libcurl could not start") }
        self.multi = multi
        let result = thread.withLock {
            pthread_create(&$0, nil, { context in
                Unmanaged<CurlLoop>.fromOpaque(context!).takeUnretainedValue().run()
                return nil
            }, Unmanaged.passRetained(self).toOpaque())
        }
        guard result == 0 else { fatalError("could not start the network thread") }
        // At exit OpenSSL takes itself down, which mustn't happen under a running transfer. What is
        // registered last is called first.
        atexit {
            CurlLoop.shared.post(.stop)
            pthread_join(CurlLoop.shared.thread.withLock { $0 }, nil)
        }
    }

    func post(_ command: Command) {
        commands.withLock { $0.append(command) }
        curl_multi_wakeup(multi)
    }

    private func run() {
        var active: [UnsafeMutableRawPointer: Transfer] = [:]
        while true {
            let new = commands.withLock { commands in
                defer { commands = [] }
                return commands
            }
            for command in new {
                switch command {
                case let .start(transfer):
                    if let easy = transfer.start(in: multi) { active[easy] = transfer }
                case let .cancel(transfer):
                    if let easy = transfer.cancel(in: multi) { active[easy] = nil }
                case .stop:
                    return
                }
            }

            var running: Int32 = 0
            curl_multi_perform(multi, &running)
            var done: UnsafeMutableRawPointer?
            var result = CURLE_OK
            while jynx_curl_next_done(multi, &done, &result) {
                if let done { active.removeValue(forKey: done)?.finish(result, in: multi) }
            }
            // Until there is something to read or write, a timeout, or a wakeup (also one since the last time).
            curl_multi_poll(multi, nil, 0, 60_000, nil)
        }
    }
}

/// One request on its way. Everything but making it is done by the thread.
private final class Transfer: @unchecked Sendable {
    /// Set before the start is posted, and nil once it has been used.
    var continuation: CheckedContinuation<Response, any Error>?

    private let request: Request
    private var easy: UnsafeMutableRawPointer?
    private var headers: UnsafeMutablePointer<curl_slist>?
    private let errorText = UnsafeMutablePointer<CChar>.allocate(capacity: Int(CURL_ERROR_SIZE))
    private var body: [UInt8] = []
    private var isTooLarge = false
    private var isCancelled = false

    init(_ request: Request) {
        self.request = request
        errorText.initialize(repeating: 0, count: Int(CURL_ERROR_SIZE))
    }

    deinit { errorText.deallocate() }

    /// Returns curl's handle for it, or nil if it is over already.
    func start(in multi: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
        if isCancelled {
            resume(.failure(CancellationError()))
            return nil
        }
        guard let easy = curl_easy_init() else {
            resume(.failure(NetworkError.unreachable("libcurl could not start a transfer")))
            return nil
        }
        self.easy = easy
        var result = configure(easy)
        if result == CURLE_OK, curl_multi_add_handle(multi, easy) != CURLM_OK { result = CURLE_FAILED_INIT }
        guard result == CURLE_OK else {
            finish(result, in: multi)
            return nil
        }
        return easy
    }

    /// Returns the handle it had, if it was running.
    func cancel(in multi: UnsafeMutableRawPointer) -> UnsafeMutableRawPointer? {
        isCancelled = true
        guard let easy else { return nil }
        resume(.failure(CancellationError()))
        close(in: multi)
        return easy
    }

    func finish(_ result: CURLcode, in multi: UnsafeMutableRawPointer) {
        guard let easy else { return }
        let outcome: Result<Response, any Error> = switch result {
        case CURLE_OK:
            .success(Response(status: jynx_curl_status(easy), headers: Self.headers(of: easy), body: body))
        case _ where isTooLarge: .failure(NetworkError.tooLarge(limit: request.maxResponseSize))
        case CURLE_OPERATION_TIMEDOUT: .failure(NetworkError.timedOut)
        case CURLE_URL_MALFORMAT: .failure(NetworkError.invalidURL(request.url))
        default:
            .failure(NetworkError.unreachable(String(cString: errorText[0] != 0 ? UnsafePointer(errorText) : curl_easy_strerror(result))))
        }
        close(in: multi)
        resume(outcome)
    }

    private func resume(_ result: Result<Response, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    private func close(in multi: UnsafeMutableRawPointer) {
        guard let easy else { return }
        curl_multi_remove_handle(multi, easy)
        curl_easy_cleanup(easy)
        curl_slist_free_all(headers)
        self.easy = nil
        headers = nil
    }

    private func configure(_ easy: UnsafeMutableRawPointer) -> CURLcode {
        var failure = CURLE_OK
        func check(_ result: CURLcode) { if failure == CURLE_OK { failure = result } }
        func set(_ option: CURLoption, _ value: Int) { check(jynx_curl_set_long(easy, option, value)) }
        func set(_ option: CURLoption, _ value: String) { check(jynx_curl_set_string(easy, option, value)) }

        check(jynx_curl_set_error_buffer(easy, errorText))
        set(CURLOPT_URL, request.url)
        set(CURLOPT_PROTOCOLS_STR, "http,https")
        set(CURLOPT_REDIR_PROTOCOLS_STR, "http,https")
        // As browsers do: a POST becomes a GET after a 301, 302 or 303, and other methods only after a 303.
        set(CURLOPT_FOLLOWLOCATION, Int(CURLFOLLOW_OBEYCODE))
        set(CURLOPT_MAXREDIRS, 20)
        set(CURLOPT_ACCEPT_ENCODING, "")  // whatever curl can unpack
        set(CURLOPT_USERAGENT, "Jynx")    // some servers refuse requests without one
        set(CURLOPT_NOSIGNAL, 1)
        set(CURLOPT_QUICK_EXIT, 1)        // don't wait for a slow name lookup after cancelling
        if let timeout = request.timeout {
            // 0 would be no limit.
            set(CURLOPT_TIMEOUT_MS, Int(min(max(1, timeout * 1000), Double(Int32.max))))
        }

        switch request.method {
        case .get: break
        case .head: set(CURLOPT_NOBODY, 1)
        case .post, .put, .patch, .delete:
            // An empty one if there is none: without it, curl wouldn't make it a GET after a 303.
            let body = request.body ?? []
            check(body.withUnsafeBytes { jynx_curl_set_body(easy, $0.baseAddress, $0.count) })
            if request.method != .post {
                set(CURLOPT_CUSTOMREQUEST, request.method.rawValue)
                set(CURLOPT_POSTREDIR, Int(CURL_REDIR_POST_301 | CURL_REDIR_POST_302))  // only a POST changes after these
            }
        }

        for (name, value) in request.headers {
            // curl's way to write an empty one: without the semicolon, it removes the header.
            addHeader(value.allSatisfy { $0 == " " || $0 == "\t" } ? "\(name);" : "\(name): \(value)")
        }
        // Leave out what curl adds to a body by itself: a wait for the server's consent, and a guess at the type.
        addHeader("Expect:")
        if !request.headers.keys.contains(where: { $0.lowercased() == "content-type" }) { addHeader("Content-Type:") }
        check(jynx_curl_set_headers(easy, headers))

        check(jynx_curl_set_writer(easy, { bytes, size, count, context in
            let transfer = Unmanaged<Transfer>.fromOpaque(context!).takeUnretainedValue()
            return transfer.receive(UnsafeRawBufferPointer(start: bytes, count: size * count))
        }, Unmanaged.passUnretained(self).toOpaque()))
        return failure
    }

    private func addHeader(_ line: String) {
        if let longer = curl_slist_append(headers, line) { headers = longer }
    }

    /// Returns how much was taken. Anything but all of it makes curl stop.
    private func receive(_ bytes: UnsafeRawBufferPointer) -> Int {
        guard bytes.count <= request.maxResponseSize - body.count else {
            isTooLarge = true
            return Int(CURL_WRITEFUNC_ERROR)
        }
        body.append(contentsOf: bytes)
        return bytes.count
    }

    /// Those of the last response, after any redirects.
    private static func headers(of easy: UnsafeMutableRawPointer) -> [String: String] {
        var headers: [String: String] = [:]
        var last: UnsafeMutablePointer<curl_header>?
        while let header = curl_easy_nextheader(easy, UInt32(CURLH_HEADER), -1, last) {
            let name = String(cString: header.pointee.name).lowercased(), value = String(cString: header.pointee.value)
            headers[name] = headers[name].map { "\($0), \(value)" } ?? value
            last = header
        }
        return headers
    }
}
#endif
