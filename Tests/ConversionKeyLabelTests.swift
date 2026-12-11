// swiftc SumibiCore/CompositionTracker.swift Tests/ConversionKeyLabelTests.swift -o /tmp/key-label-tests
@main
struct ConversionKeyLabelTests {
    static func main() {
        let cases = [
            ("", "変換"), ("nihongo", "範囲を変換"), ("ABC 123!?.,/-", "範囲を変換"),
            ("かな", "範囲を直す"), ("カナ", "範囲を直す"), ("ｶﾅ", "範囲を直す"),
            ("漢字", "範囲を直す"), ("𠮷", "範囲を直す"), ("ABC 123あ!", "範囲を直す"),
            ("ABC 123!", "範囲を変換"), ("", "変換")
        ]
        for (selection, expected) in cases {
            precondition(ConversionKeyLabel(selection: selection).rawValue == expected, selection)
        }
        print("Conversion key label checks passed")
    }
}
