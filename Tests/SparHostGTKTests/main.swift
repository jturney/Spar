// The Linux host's tests, run by this executable's real main thread: it initializes GTK, runs
// GTK's loop and drains Swift's main queue from it, as an app does, while swift-testing runs the
// tests, so a test of the main actor is always on the thread GTK and WebKitGTK were initialized
// on.
//
//   SparGtkTests [--filter <regex>]... [--skip <regex>]...

#if os(Linux)
    import CGtk
    import Foundation
    import SparHostGTK

    var filters: [String] = []
    var skips: [String] = []
    var arguments = CommandLine.arguments.dropFirst()
    while let argument = arguments.popFirst() {
        switch (argument, arguments.first) {
        case ("--filter", let value?):
            filters.append(value)
            arguments.removeFirst()
        case ("--skip", let value?):
            skips.append(value)
            arguments.removeFirst()
        default:
            FileHandle.standardError.write(
                Data("usage: SparGtkTests [--filter <regex>]... [--skip <regex>]...\n".utf8))
            exit(2)
        }
    }

    GtkMainThread.claim()
    // Swift's main queue runs on GTK's loop, on this thread, as in an app.
    MainLoop.runMainQueueInGTK()
    let loop = g_main_loop_new(nil, 0)
    let filtersToRun = filters
    let skipsToRun = skips
    Task.detached {
        exit(await TestRunner.run(filters: filtersToRun, skips: skipsToRun))
    }
    g_main_loop_run(loop)
#else
    print("SparGtkTests runs on Linux only")
#endif
