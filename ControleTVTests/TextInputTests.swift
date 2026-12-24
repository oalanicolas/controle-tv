import XCTest
@testable import ControleTV

@MainActor
final class TextInputTests: XCTestCase {
    private func json(_ text: String) -> [String: Any] {
        try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
    }

    // MARK: Samsung

    func testSamsungIMEStartInput() {
        let event = TVTextInputParser.samsung(json: json(#"{"event":"ms.remote.imeStart","from":"host","data":"input"}"#))
        XCTAssertEqual(event, TVTextInputEvent(kind: .began, field: .text))
    }

    func testSamsungIMEStartWithoutData() {
        let event = TVTextInputParser.samsung(json: json(#"{"event":"ms.remote.imeStart","from":"host"}"#))
        XCTAssertEqual(event?.kind, .began)
        XCTAssertEqual(event?.field, .text)
    }

    func testSamsungIMEStartPassword() {
        let event = TVTextInputParser.samsung(json: json(#"{"event":"ms.remote.imeStart","from":"host","data":"password"}"#))
        XCTAssertEqual(event?.field, .password)
        XCTAssertEqual(TVTextInputParser.samsungFieldKind("TV_PLUGIN_PA$$WORD"), .password)
        XCTAssertEqual(TVTextInputParser.samsungFieldKind(["inputType": "email"]), .email)
    }

    func testSamsungIMEUpdateDecodesBase64Text() {
        // "Interestelar" in base64
        let event = TVTextInputParser.samsung(json: json(#"{"event":"ms.remote.imeUpdate","from":"host","data":"SW50ZXJlc3RlbGFy"}"#))
        XCTAssertEqual(event, TVTextInputEvent(kind: .updated, field: .text, text: "Interestelar"))
        // Accents survive UTF-8 decoding: "coração"
        XCTAssertEqual(TVTextInputParser.samsungText("Y29yYcOnw6Nv"), "coração")
        XCTAssertEqual(TVTextInputParser.samsungText(""), "")
    }

    func testSamsungIMEEndAndDone() {
        XCTAssertEqual(TVTextInputParser.samsung(json: json(#"{"event":"ms.remote.imeEnd","from":"host"}"#))?.kind, .ended)
        XCTAssertEqual(TVTextInputParser.samsung(json: json(#"{"event":"ms.remote.imeDone"}"#))?.kind, .ended)
    }

    func testSamsungOtherEventsAreIgnored() {
        XCTAssertNil(TVTextInputParser.samsung(json: json(#"{"event":"ms.channel.connect","data":{"token":"123"}}"#)))
        XCTAssertNil(TVTextInputParser.samsung(json: json(#"{"method":"ms.remote.control"}"#)))
    }

    func testSamsungInputEndPayload() {
        let payload = SamsungTVController.makeInputEndPayload()
        XCTAssertEqual(payload["method"] as? String, "ms.remote.control")
        XCTAssertEqual((payload["params"] as? [String: Any])?["TypeOfRemote"] as? String, "SendInputEnd")
    }

    // MARK: LG

    func testLGFocusTrue() {
        let payload = json(#"{"returnValue":true,"focusChanged":true,"currentWidget":{"focus":true,"contentType":"text","predictionEnabled":true,"correctionEnabled":true,"hiddenText":false,"cursorPosition":0,"surroundingTextLength":0}}"#)
        XCTAssertEqual(TVTextInputParser.lg(payload: payload), TVTextInputEvent(kind: .began, field: .text))
    }

    func testLGFocusFalse() {
        let payload = json(#"{"returnValue":true,"focusChanged":true,"currentWidget":{"focus":false}}"#)
        XCTAssertEqual(TVTextInputParser.lg(payload: payload)?.kind, .ended)
    }

    func testLGHiddenTextIsPassword() {
        let payload = json(#"{"returnValue":true,"focusChanged":true,"currentWidget":{"focus":true,"contentType":"text","hiddenText":true}}"#)
        XCTAssertEqual(TVTextInputParser.lg(payload: payload)?.field, .password)
        let byType = json(#"{"currentWidget":{"focus":true,"contentType":"password"}}"#)
        XCTAssertEqual(TVTextInputParser.lg(payload: byType)?.field, .password)
    }

    func testLGEmailAndPrefill() {
        let payload = json(#"{"currentWidget":{"focus":true,"contentType":"email","value":"alan@"}}"#)
        let event = TVTextInputParser.lg(payload: payload)
        XCTAssertEqual(event?.field, .email)
        XCTAssertEqual(event?.text, "alan@")
    }

    func testLGAcknowledgementWithoutWidgetIsIgnored() {
        XCTAssertNil(TVTextInputParser.lg(payload: json(#"{"returnValue":true,"subscribed":true}"#)))
        XCTAssertNil(TVTextInputParser.lg(payload: nil))
    }

    func testLGFocusAsNumberOrString() {
        XCTAssertEqual(TVTextInputParser.lg(payload: json(#"{"currentWidget":{"focus":1}}"#))?.kind, .began)
        XCTAssertEqual(TVTextInputParser.lg(payload: json(#"{"currentWidget":{"focus":"false"}}"#))?.kind, .ended)
    }

    // MARK: Text diff

    func testDiffTypingOneLetter() {
        XCTAssertEqual(TVTextEdit.between("cas", "casa"), TVTextEdit(deleteCount: 0, insert: "a"))
    }

    func testDiffBackspace() {
        XCTAssertEqual(TVTextEdit.between("casa", "cas"), TVTextEdit(deleteCount: 1, insert: ""))
    }

    func testDiffReplaceMiddle() {
        XCTAssertEqual(TVTextEdit.between("casa azul", "casa verde"), TVTextEdit(deleteCount: 4, insert: "verde"))
    }

    func testDiffClearAndStart() {
        XCTAssertEqual(TVTextEdit.between("abc", ""), TVTextEdit(deleteCount: 3, insert: ""))
        XCTAssertEqual(TVTextEdit.between("", "oi"), TVTextEdit(deleteCount: 0, insert: "oi"))
        XCTAssertTrue(TVTextEdit.between("igual", "igual").isEmpty)
    }

    func testDiffKeepsEmojiWhole() {
        XCTAssertEqual(TVTextEdit.between("oi 👨‍👩‍👧‍👦", "oi "), TVTextEdit(deleteCount: 1, insert: ""))
        XCTAssertEqual(TVTextEdit.between("coração", "coraçã"), TVTextEdit(deleteCount: 1, insert: ""))
    }
}
