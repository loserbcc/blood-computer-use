// Has Calculator work out 7 × 6, from Swift.
//
//   sh build.sh && sh examples/build.sh && build/sums-swift

import Foundation

struct Reply: Decodable {
    let text: String
    let refused: Bool
    let jpeg: Data?
}

struct Failure: Error {
    let status: Int32
}

/// One piece of work. Use it from the main thread, or from another while an app's event loop runs.
final class Computer {
    private var session: UInt64 = 0

    init(name: String, mode: UInt32 = COMPUTER_USE_ASK) throws {
        let name = Array(name.utf8)
        try check(computer_use_open(name, name.count, mode, &session))
    }

    func call(_ tool: String, _ given: String = "{}") throws -> Reply {
        let (tool, given) = (Array(tool.utf8), Array(given.utf8))
        var length: UInt64 = 0
        try check(computer_use_call(session, tool, tool.count, given, given.count, &length))
        var answer = [UInt8](repeating: 0, count: Int(length))
        try check(computer_use_answer(session, &answer, answer.count))
        return try JSONDecoder().decode(Reply.self, from: Data(answer))
    }

    deinit { computer_use_close(session) }

    private func check(_ status: Int32) throws {
        if status != COMPUTER_USE_OK { throw Failure(status: status) }
    }
}

@main
struct Sums {
    static func main() throws {
        let mac = try Computer(name: "Sums")
        _ = try mac.call("open", #"{"app": "Calculator"}"#)
        _ = try mac.call("act", #"{"steps": [{"do": "press", "key": "Escape"}, {"do": "type", "text": "7*6="}]}"#)
        print(try mac.call("view", #"{"read": true}"#).text)
    }
}
