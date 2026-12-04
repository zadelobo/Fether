import XCTest
@testable import PhoneDriveCore

final class MessagePackTests: XCTestCase {
    func testDecodesSpecExampleFrame() throws {
        // NT4 spec, "Binary Data Frames": topic 50, t = 2 min, double 0.1234.
        let bytes: [UInt8] = [0x94, 0x32, 0xD2, 0x07, 0x27, 0x0E, 0x00, 0x01,
                              0xCB, 0x3F, 0xBF, 0x97, 0x24, 0x74, 0x53, 0x8E, 0xF3]
        let msgs = try NT4Wire.decodeBinaryFrame(bytes)
        XCTAssertEqual(msgs.count, 1)
        XCTAssertEqual(msgs[0].id, 50)
        XCTAssertEqual(msgs[0].timestampMicros, 120_000_000)
        XCTAssertEqual(msgs[0].typeCode, 1)
        XCTAssertEqual(msgs[0].value, .double(0.1234))
    }

    func testEncodesSameValueCompactly() throws {
        var w = MessagePackWriter()
        NT4Wire.encodeValue(pubuid: 50, timestampMicros: 120_000_000, value: .double(0.1234), into: &w)
        // Positive timestamp uses uint32 (0xCE) rather than the spec example's int32; both are valid.
        XCTAssertEqual(w.bytes, [0x94, 0x32, 0xCE, 0x07, 0x27, 0x0E, 0x00, 0x01,
                                 0xCB, 0x3F, 0xBF, 0x97, 0x24, 0x74, 0x53, 0x8E, 0xF3])
    }

    func testIntegerRoundTrip() throws {
        let values: [Int64] = [0, 1, 127, 128, 255, 256, 65535, 65536, 1 << 32, Int64.max,
                               -1, -32, -33, -128, -129, -32768, -32769, Int64(Int32.min) - 1, Int64.min]
        for v in values {
            var w = MessagePackWriter()
            w.write(v)
            var r = MessagePackReader(w.bytes)
            XCTAssertEqual(try r.read().int64, v, "value \(v)")
            XCTAssertTrue(r.isAtEnd)
        }
    }

    func testTimeSyncRequestShape() throws {
        let bytes = NT4Wire.encodeTimeSyncRequest(localMicros: 123_456)
        let msgs = try NT4Wire.decodeBinaryFrame(bytes)
        XCTAssertEqual(msgs, [NT4BinaryMessage(id: -1, timestampMicros: 0, typeCode: 2, value: .uint(123_456))])
    }

    func testArraysAndStringsRoundTrip() throws {
        var w = MessagePackWriter()
        NT4Wire.encodeValue(pubuid: 1, timestampMicros: 5, value: .doubleArray([0.5, -1, 1, 0]), into: &w)
        NT4Wire.encodeValue(pubuid: 2, timestampMicros: 5, value: .booleanArray([true, false]), into: &w)
        NT4Wire.encodeValue(pubuid: 3, timestampMicros: 5, value: .string(String(repeating: "x", count: 40)), into: &w)
        let msgs = try NT4Wire.decodeBinaryFrame(w.bytes)
        XCTAssertEqual(msgs.count, 3)
        XCTAssertEqual(msgs[0].value, .array([.double(0.5), .double(-1), .double(1), .double(0)]))
        XCTAssertEqual(msgs[1].value, .array([.bool(true), .bool(false)]))
        XCTAssertEqual(msgs[2].value, .string(String(repeating: "x", count: 40)))
    }

    func testSkipsMalformedMessagesAndThrowsOnTruncation() throws {
        var w = MessagePackWriter()
        w.writeArrayHeader(2); w.write(Int64(1)); w.write(Int64(2))          // wrong length: skipped
        NT4Wire.encodeValue(pubuid: 7, timestampMicros: 9, value: .int(3), into: &w)
        XCTAssertEqual(try NT4Wire.decodeBinaryFrame(w.bytes).map(\.id), [7])
        XCTAssertThrowsError(try NT4Wire.decodeBinaryFrame(Array(w.bytes.dropLast())))
    }

    func testParsesControlFramesAndIgnoresJunk() {
        let text = """
        [{"method":"announce","params":{"name":"/PhoneDrive/axes","id":3,"type":"double[]","pubuid":1,"properties":{}}},
         {"method":"bogus","params":{}}, 5, {"method":"unannounce","params":{"name":"/x","id":9}},
         {"method":"announce","params":"notanobject"}]
        """
        let msgs = NT4Wire.parseTextFrame(text)
        XCTAssertEqual(msgs, [
            .announce(.init(name: "/PhoneDrive/axes", id: 3, type: "double[]", pubuid: 1)),
            .unannounce(name: "/x", id: 9),
        ])
    }

    func testPublishFrameIsJSONArray() throws {
        let frame = NT4Wire.textFrame([NT4Wire.publish(name: "/a", pubuid: 1, type: "int")])
        let obj = try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [[String: Any]]
        XCTAssertEqual(obj?.first?["method"] as? String, "publish")
        let params = obj?.first?["params"] as? [String: Any]
        XCTAssertEqual(params?["name"] as? String, "/a")
        XCTAssertEqual(params?["pubuid"] as? Int, 1)
        XCTAssertEqual(params?["type"] as? String, "int")
    }
}
