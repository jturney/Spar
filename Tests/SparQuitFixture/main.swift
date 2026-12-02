// A desktop app that does what RemoteApp.run does on macOS, with its windows kept offscreen,
// for the quit tests in SparHostAppKitTests, which launch it as a process and signal it so the
// quit goes through AppKit's own terminate path.
//
//   SparQuitFixture quick     onQuit says so and returns
//   SparQuitFixture blocking  onQuit waits far longer than the test does
//
// It says "[fixture] ready" once its run loop is going, "[fixture] onQuit" when the handler
// starts and "[fixture] finished" when it returns. It does nothing elsewhere than macOS.

#if os(macOS)
    import AppKit
    import Foundation
    import SparHostAppKit
    import SparNative

    func say(_ line: String) {
        FileHandle.standardError.write(Data("[fixture] \(line)\n".utf8))
    }

    MainActor.assumeIsolated {
        let blocking = CommandLine.arguments.dropFirst().first == "blocking"
        let handler = QuitHandler(timeout: blocking ? .seconds(60) : .seconds(3)) {
            say("onQuit")
            if blocking {
                try? await Task.sleep(for: .seconds(60))
            }
            say("finished")
        }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        // Nothing listens there: the window shows that it can't reach the server.
        guard let address = URL(string: "http://127.0.0.1:1/") else { exit(2) }
        let remote = RemoteApplication(
            name: "Fixture",
            launch: RemoteLaunch(.fixed(address)),
            quitHandlers: [handler], showsWindows: false)
        application.delegate = remote.delegate
        remote.handleSignals()
        remote.start()
        DispatchQueue.main.async { say("ready") }
        application.run()
        exit(0)
    }
#else
    print("SparQuitFixture runs on macOS only.")
#endif
