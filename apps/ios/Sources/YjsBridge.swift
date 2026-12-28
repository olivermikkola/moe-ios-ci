import Foundation
import JavaScriptCore

/// Stillroom stores a page body as a Yjs `XmlFragment`. JavaScriptCore runs the
/// same MIT-licensed Yjs build the web editor uses, so the phone can produce a
/// real Yjs update without a web view and without a second document format.
///
/// Plain-text saving replaces every block with a paragraph. Stillroom keeps the
/// previous revision, and the editor says so before saving.
@MainActor
enum YjsBridge {
    enum BridgeError: LocalizedError {
        case missingRuntime
        case failed(String)

        var errorDescription: String? {
            switch self {
            case .missingRuntime: return "The page editor couldn't start. Reopen the app and try again."
            case .failed(let message): return message.isEmpty ? "The page editor couldn't make that change." : message
            }
        }
    }

    private static var context: JSContext?

    static func replaceText(documentBase64: String, text: String) throws -> String {
        let runtime = try runtime()
        guard let function = runtime.objectForKeyedSubscript("moeReplaceText") else {
            throw BridgeError.missingRuntime
        }
        var raised: String?
        runtime.exceptionHandler = { _, exception in
            raised = exception?.toString()
        }
        runtime.exception = nil
        let result = function.call(withArguments: [documentBase64, text])
        if let raised {
            throw BridgeError.failed(raised)
        }
        if let exception = runtime.exception {
            throw BridgeError.failed(exception.toString())
        }
        guard let value = result?.toString(), !value.isEmpty else {
            throw BridgeError.failed("The page editor returned an empty update.")
        }
        return value
    }

    private static func runtime() throws -> JSContext {
        if let context { return context }
        guard let url = Bundle.main.url(forResource: "yjs", withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let context = JSContext()
        else {
            throw BridgeError.missingRuntime
        }
        var loadError: String?
        context.exceptionHandler = { _, exception in
            loadError = exception?.toString()
        }
        // JavaScriptCore in an app doesn't always expose Web Crypto. Yjs only
        // needs it for a random client id, so a Math.random fallback is enough;
        // the device token and every security decision stay in native code.
        context.evaluateScript("""
        if (typeof globalThis.crypto === 'undefined') {
          globalThis.crypto = { getRandomValues: function (array) {
            for (var i = 0; i < array.length; i++) { array[i] = Math.floor(Math.random() * 4294967296); }
            return array;
          } };
        }
        """)
        context.evaluateScript(source, withSourceURL: url)
        if let loadError {
            throw BridgeError.failed(loadError)
        }
        self.context = context
        return context
    }
}
