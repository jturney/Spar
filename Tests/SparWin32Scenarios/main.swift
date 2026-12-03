// End-to-end scenarios for the Windows host, each run as its own process.
//
// WebView2 needs a thread in COM's single-threaded apartment that pumps its window messages,
// and under the test runner the main actor runs on Dispatch worker threads that COM has put in
// its multithreaded apartment. So each scenario runs here, on this process's main thread,
// through the host's real message loop, as an app does; SparHostWin32Tests launches one per
// test and checks that it exits 0.
//
//   SparWin32Scenarios <scenario>
//
// It prints each failed check, and "[scenario] passed" or "[scenario] failed" at the end.

#if os(Windows)
    import CWebView2
    import Foundation
    import SparHostWin32

    let arguments = CommandLine.arguments.dropFirst()
    // The app a scenario launches twice, to see a second launch find the first.
    if arguments.first == "single-instance-app", arguments.count == 4 {
        let rest = Array(arguments)
        Scenarios.singleInstanceApp(name: rest[1], counter: rest[2], forwarded: rest[3])
    }
    guard let name = arguments.first, let scenario = Scenarios.all[name] else {
        print("usage: SparWin32Scenarios <\(Scenarios.all.keys.sorted().joined(separator: "|"))>")
        exit(2)
    }
    Task { @MainActor in
        let check = Check()
        await scenario(check)
        print(check.failures == 0 ? "[scenario] passed" : "[scenario] failed")
        fflush(stdout)
        spar_win_quit(check.failures == 0 ? 0 : 1)
    }
    exit(MainLoop.run())
#else
    print("SparWin32Scenarios runs on Windows only")
#endif
