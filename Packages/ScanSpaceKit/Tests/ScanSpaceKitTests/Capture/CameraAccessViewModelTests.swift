import Testing
@testable import ScanSpaceKit

@MainActor
private final class FakeCameraAuthorizer: CameraAuthorizing {
    let access: CameraAccess
    let answer: Bool
    private(set) var requestCount = 0

    init(access: CameraAccess, answer: Bool = false) {
        self.access = access
        self.answer = answer
    }

    func requestAccess() async -> Bool {
        requestCount += 1
        return answer
    }
}

@MainActor
@Suite("Camera access")
struct CameraAccessViewModelTests {
    @Test func grantedAccessNeedsNoPrompt() async {
        let authorizer = FakeCameraAuthorizer(access: .granted)
        let vm = CameraAccessViewModel(authorizer: authorizer)
        #expect(vm.state == .checking)

        await vm.check()

        #expect(vm.state == .granted)
        #expect(authorizer.requestCount == 0)
    }

    @Test func deniedAccessIsShownWithoutPrompt() async {
        let authorizer = FakeCameraAuthorizer(access: .denied)
        let vm = CameraAccessViewModel(authorizer: authorizer)

        await vm.check()

        #expect(vm.state == .denied)
        #expect(authorizer.requestCount == 0)
    }

    @Test(arguments: [true, false])
    func undeterminedAccessFollowsTheAnswer(answer: Bool) async {
        let authorizer = FakeCameraAuthorizer(access: .undetermined, answer: answer)
        let vm = CameraAccessViewModel(authorizer: authorizer)

        await vm.check()

        #expect(vm.state == (answer ? .granted : .denied))
        #expect(authorizer.requestCount == 1)
    }
}
