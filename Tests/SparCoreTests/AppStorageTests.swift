import Foundation
import Observation
import Testing

@testable import SparCore

private enum Sort: String, AppStorageValue {
    case name, date
}

private enum Level: Int, AppStorageValue {
    case low = 1
    case high = 2
}

extension AppStorageKey where Value == Bool {
    fileprivate static let collapsed = AppStorageKey("sidebar.collapsed", default: false)
    fileprivate static let enabled = AppStorageKey("feature.enabled", default: true)
}

extension AppStorageKey where Value == Int {
    fileprivate static let count = AppStorageKey("list.count", default: 3)
}

extension AppStorageKey where Value == Double {
    fileprivate static let zoom = AppStorageKey("view.zoom", default: 1.5)
}

extension AppStorageKey where Value == String {
    fileprivate static let title = AppStorageKey("doc.title", default: "Untitled")
}

extension AppStorageKey where Value == [UInt8] {
    fileprivate static let token = AppStorageKey("doc.token", default: [1, 2])
}

extension AppStorageKey where Value == Sort {
    fileprivate static let sort = AppStorageKey("list.sort", default: .name)
}

extension AppStorageKey where Value == Level {
    fileprivate static let level = AppStorageKey("list.level", default: .low)
}

private final class Counter: @unchecked Sendable {
    var count = 0
}

/// A view's properties, as a view declares them.
@MainActor
private struct Properties {
    @AppStorage(.collapsed) var collapsed
    @AppStorage(.count) var count
    @AppStorage(.zoom) var zoom
    @AppStorage(.title) var title
    @AppStorage(.token) var token
    @AppStorage(.sort) var sort
    @AppStorage(.level) var level
}

/// The one global these tests share is the backend, so they run one at a time.
@MainActor
@Suite(.serialized) struct AppStorageTests {
    private func freshBackend(_ values: [String: StoredValue] = [:]) -> InMemorySettings {
        let backend = InMemorySettings(values)
        SettingsBackend.current = backend
        return backend
    }

    @Test func aKeyThatWasNeverWrittenReadsItsDefault() {
        _ = freshBackend()
        let properties = Properties()
        #expect(properties.collapsed == false)
        #expect(properties.count == 3)
        #expect(properties.zoom == 1.5)
        #expect(properties.title == "Untitled")
        #expect(properties.token == [1, 2])
        #expect(properties.sort == .name)
        #expect(properties.level == .low)
    }

    @Test func aWriteGoesToTheBackendAndCanBeReadBack() {
        let backend = freshBackend()
        let properties = Properties()
        properties.collapsed = true
        properties.count = 9
        properties.zoom = 2.25
        properties.title = "Notes"
        properties.token = [255, 0, 7]
        properties.sort = .date
        properties.level = .high
        #expect(backend.get("sidebar.collapsed") == .bool(true))
        #expect(backend.get("list.count") == .int(9))
        #expect(backend.get("view.zoom") == .double(2.25))
        #expect(backend.get("doc.title") == .string("Notes"))
        #expect(backend.get("doc.token") == .bytes([255, 0, 7]))
        #expect(backend.get("list.sort") == .string("date"))
        #expect(backend.get("list.level") == .int(2))
        #expect(properties.collapsed)
        #expect(properties.count == 9)
        #expect(properties.zoom == 2.25)
        #expect(properties.title == "Notes")
        #expect(properties.token == [255, 0, 7])
        #expect(properties.sort == .date)
        #expect(properties.level == .high)
    }

    @Test func aValueTheBackendAlreadyHasIsReadAtOnce() {
        _ = freshBackend(["sidebar.collapsed": .bool(true), "list.sort": .string("date")])
        let properties = Properties()
        #expect(properties.collapsed)
        #expect(properties.sort == .date)
    }

    @Test func twoPropertiesOfOneKeyShareWrites() {
        let backend = freshBackend()
        let first = Properties()
        let second = Properties()
        first.collapsed = true
        #expect(second.collapsed)
        second.count = 12
        #expect(first.count == 12)
        #expect(backend.get("list.count") == .int(12))
    }

    @Test func aWriteInOnePropertyTellsWhatReadTheOther() {
        _ = freshBackend()
        let first = Properties()
        let second = Properties()
        let changes = Counter()
        withObservationTracking {
            _ = second.collapsed
        } onChange: {
            changes.count += 1
        }
        first.collapsed = true
        #expect(changes.count == 1)
    }

    @Test func aWriteThatChangesNothingTellsNoOne() {
        let backend = freshBackend(["sidebar.collapsed": .bool(true)])
        let properties = Properties()
        let changes = Counter()
        withObservationTracking {
            _ = properties.collapsed
        } onChange: {
            changes.count += 1
        }
        properties.collapsed = true
        #expect(changes.count == 0)
        #expect(backend.get("sidebar.collapsed") == .bool(true))
    }

    @Test func theProjectedBindingReadsAndWrites() {
        _ = freshBackend()
        let properties = Properties()
        let binding = properties.$collapsed
        #expect(binding.wrappedValue == false)
        binding.wrappedValue = true
        #expect(properties.collapsed)
        properties.collapsed = false
        #expect(binding.wrappedValue == false)
    }

    @Test func aValueOfAnotherTypeReadsAsTheDefault() {
        _ = freshBackend([
            "sidebar.collapsed": .string("yes"),
            "list.count": .double(2.5),
            "view.zoom": .string("big"),
            "doc.title": .int(4),
            "doc.token": .string("abc"),
            "list.sort": .int(1),
        ])
        let properties = Properties()
        #expect(properties.collapsed == false)
        #expect(properties.count == 3)
        #expect(properties.zoom == 1.5)
        #expect(properties.title == "Untitled")
        #expect(properties.token == [1, 2])
        #expect(properties.sort == .name)
    }

    @Test func aWrongTypedValueIsReplacedByTheNextWrite() {
        let backend = freshBackend(["list.count": .string("many")])
        let properties = Properties()
        #expect(properties.count == 3)
        properties.count = 4
        #expect(properties.count == 4)
        #expect(backend.get("list.count") == .int(4))
    }

    @Test func aRawValueTheTypeHasNoCaseForReadsAsTheDefault() {
        _ = freshBackend(["list.sort": .string("size"), "list.level": .int(7)])
        let properties = Properties()
        #expect(properties.sort == .name)
        #expect(properties.level == .low)
    }

    @Test func aWholeNumberIsAValidDouble() {
        _ = freshBackend(["view.zoom": .int(2)])
        #expect(Properties().zoom == 2)
    }

    @Test func aNumberIsNotABoolean() {
        _ = freshBackend(["sidebar.collapsed": .int(1)])
        #expect(Properties().collapsed == false)
    }

    @Test func aRawRepresentableEnumRoundTripsThroughAFreshReader() {
        let backend = freshBackend()
        do {
            let properties = Properties()
            properties.sort = .date
            properties.level = .high
        }
        // The cells are gone with the properties; the next reader starts from the backend.
        let again = Properties()
        #expect(again.sort == .date)
        #expect(again.level == .high)
        #expect(backend.get("list.sort") == .string("date"))
    }

    @Test func theDefaultIsNotWrittenUntilTheValueIs() {
        let backend = freshBackend()
        _ = Properties().collapsed
        #expect(backend.get("sidebar.collapsed") == nil)
    }

    @Test func aKeyKeepsItsNameAndDefault() {
        let key = AppStorageKey("a.b", default: 5)
        #expect(key.name == "a.b")
        #expect(key.defaultValue == 5)
    }

    @Test func settingTheBackendForgetsWhatWasRead() {
        _ = freshBackend(["list.count": .int(5)])
        let before = Properties()
        #expect(before.count == 5)
        _ = freshBackend(["list.count": .int(6)])
        #expect(Properties().count == 6)
    }

    @Test func storedValuesRoundTripThroughJSON() throws {
        let values: [StoredValue] = [
            .bool(true), .bool(false), .int(-4), .int(0), .double(2.5), .string("a \"b\""),
            .string(""), .bytes([]), .bytes([0, 1, 254, 255]),
        ]
        for value in values {
            let data = try JSONEncoder().encode(["k": value])
            let back = try JSONDecoder().decode([String: StoredValue].self, from: data)
            #expect(back["k"] == value, "\(value)")
        }
    }

    @Test func aWholeDoubleComesBackFromJSONAsTheSameNumber() throws {
        let data = try JSONEncoder().encode(["k": StoredValue.double(2)])
        let back = try #require(
            try JSONDecoder().decode([String: StoredValue].self, from: data)["k"])
        #expect(Double(storedValue: back) == 2)
    }
}
