// Runs the LunoTests suites in-process with Swift Testing's own entry point:
// no app host, so nothing touches the real database, Keychain or Accessibility state.
import Foundation
import Testing

@main struct UnitTestsMain {
    static func main() async {
        let code = await Testing.__swiftPMEntryPoint() as CInt
        exit(code)
    }
}
