import SparCore
import SparHeadless
import SparProtocol
import Testing

@testable import SparRuntime

/// Several views that add no element of their own, so a modifier on it meets all of them.
private struct Fragment<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View { content }
}

@MainActor
@Suite struct ModifierEffectTests {
    // MARK: Styles

    @Test func opacityIsAStyleOnTheFirstElement() throws {
        let host = HeadlessHost()
        try host.mount(Text("Dim").opacity(0.4))
        let element = try #require(host.find(text: "Dim"))
        #expect(element.styles["opacity"]?.description == "0.4")
        #expect(host.warnings.isEmpty)
    }

    @Test func aWholeOpacityHasNoTrailingZero() throws {
        let host = HeadlessHost()
        try host.mount(Text("Full").opacity(1))
        #expect(host.find(text: "Full")?.styles["opacity"]?.description == "1")
    }

    @Test func opacityOutsideTheRangeIsClampedWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("High").opacity(1.5)
                Text("Low").opacity(-2)
            })
        #expect(host.find(text: "High")?.styles["opacity"]?.description == "1")
        #expect(host.find(text: "Low")?.styles["opacity"]?.description == "0")
        #expect(host.warnings.count == 2)
        #expect(host.warnings.allSatisfy { $0.contains("opacity") })
    }

    @Test func aNotANumberOpacityIsIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(Text("Nan").opacity(.nan))
        #expect(host.find(text: "Nan")?.styles["opacity"] == nil)
        #expect(host.warnings.count == 1)
    }

    @Test func changingOpacitySendsOnlySetStyle() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").opacity(0.5))
        try host.update(Text("a").opacity(0.25))
        #expect(host.lastOps == ["setStyle 2 \"opacity\"=\"0.25\""])
    }

    @Test func aStyleIsUsedUpByTheFirstElement() throws {
        let host = HeadlessHost()
        try host.mount(VStack { Text("Inner") }.opacity(0.5))
        #expect(host.find(text: "Inner")?.styles["opacity"] == nil)
        #expect(host.find(kind: "div")?.styles["opacity"]?.description == "0.5")
    }

    @Test func aStyleGoesOnEachTopLevelElementOfAFragment() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Fragment {
                    Text("a")
                    Text("b")
                }.opacity(0.5)
            })
        #expect(host.find(text: "a")?.styles["opacity"]?.description == "0.5")
        #expect(host.find(text: "b")?.styles["opacity"]?.description == "0.5")
    }

    @Test func theModifierStyleListIsPinned() {
        #expect(modifierStyleNames == ["opacity", "--spar-line-limit", "grid-column-end"])
        #expect(isAllowedModifierStyle(name: "opacity", value: .string("0.4")))
        #expect(isAllowedModifierStyle(name: "--spar-line-limit", value: .string("3")))
        #expect(
            isAllowedModifierStyle(
                name: "opacity", value: .string("var(--spar-chart-area-opacity)")))
        // Not on the list, not a token or a unitless number, or not a string at all.
        #expect(!isAllowedModifierStyle(name: "color", value: .string("1")))
        #expect(!isAllowedModifierStyle(name: "opacity", value: .string("40%")))
        #expect(!isAllowedModifierStyle(name: "opacity", value: .string("red")))
        #expect(!isAllowedModifierStyle(name: "opacity", value: .string("var(--other)")))
        #expect(!isAllowedModifierStyle(name: "opacity", value: .string("var(--spar-a) 3px")))
        #expect(!isAllowedModifierStyle(name: "opacity", value: .float(0.4)))
    }

    @Test func aStyleOffTheListIsNotSent() {
        let rendering = ElementRendering(description: ElementDescription(kind: "div"))
        let applied = applyingModifierEffects(
            to: rendering, styles: ["width": .string("10px"), "opacity": .string("0.5")],
            attributes: [:])
        #expect(applied.rendering.description.styles == ["opacity": .string("0.5")])
        #expect(applied.warnings.count == 1)
    }

    // MARK: Classes

    @Test func cornerRadiusClipShapeBorderAndTintAreClasses() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("r").cornerRadius(.medium)
                Text("s").clipShape(.rect(cornerRadius: .large))
                Text("q").clipShape(.rect())
                Text("c").clipShape(.circle)
                Text("p").clipShape(.capsule)
                Text("n").cornerRadius(.none)
                Text("b").border()
                Text("f").border(.field)
                Text("a").border(.accent)
                Text("d").border(.destructive)
                Text("t").tint(.destructive)
                Text("u").tint(.accent)
            })
        let expected = [
            "r": "spar-radius-md", "s": "spar-radius-lg", "q": "spar-clip", "c": "spar-clip-circle",
            "p": "spar-radius-full", "n": "spar-radius-none", "b": "spar-border-divider",
            "f": "spar-border-field", "a": "spar-border-accent", "d": "spar-border-destructive",
            "t": "spar-tint-destructive", "u": "spar-tint-accent",
        ]
        for (text, name) in expected {
            let element = try #require(host.find(text: text))
            #expect(element.classes == ["spar-text", name, "spar-compress-h"], "\(text)")
        }
    }

    @Test func aTintCloserToTheContentWins() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("a").tint(.accent).tint(.destructive)
                Text("d").tint(.destructive).tint(.accent)
            })
        #expect(
            host.find(text: "a")?.classes == ["spar-text", "spar-tint-accent", "spar-compress-h"])
        #expect(
            host.find(text: "d")?.classes == [
                "spar-text", "spar-tint-destructive", "spar-compress-h",
            ])
    }

    @Test func foregroundStylesAccentAndDestructive() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("a").foregroundStyle(.accent)
                Text("d").foregroundStyle(.destructive)
            })
        #expect(host.find(text: "a")?.classes.contains("spar-foreground-accent") == true)
        #expect(host.find(text: "d")?.classes.contains("spar-foreground-destructive") == true)
    }

    @Test func aButtonCarriesItsRoleAndForegroundClassesOnItsOwnElement() throws {
        // The stylesheet decides what a destructive or foreground-styled button looks like from
        // these classes, so they must reach the button's own element, in either order against
        // the button style.
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Delete", role: .destructive) {}.buttonStyle(.bordered)
                Button("Plain") {}.buttonStyle(.bordered).foregroundStyle(.destructive)
                Button("Reversed") {}.foregroundStyle(.destructive).buttonStyle(.borderless)
            })
        let buttons = host.findAll { $0.kind == "button" }
        #expect(buttons.count == 3)
        let classes = buttons.map { Set($0.classes) }
        #expect(
            classes[0].isSuperset(of: [
                "spar-button", "spar-button-destructive", "spar-button-style-bordered",
            ]))
        #expect(
            classes[1].isSuperset(of: [
                "spar-button", "spar-foreground-destructive", "spar-button-style-bordered",
            ]))
        #expect(
            classes[2].isSuperset(of: [
                "spar-button", "spar-foreground-destructive", "spar-button-style-borderless",
            ]))
    }

    @Test func thePlainStyleMarksEachButtonAndMenuButtonItReaches() throws {
        // A plain button inherits the text color around it, which a custom property can't
        // carry, so the nearest style is resolved in Swift and named on the button itself.
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Plain") {}
                Menu("Options") { Button("Copy") {} }
                VStack { Button("Nested bordered") {} }.buttonStyle(.bordered)
                VStack { Button("Nested automatic") {} }.buttonStyle(.automatic)
            }
            .buttonStyle(.plain))
        let named = { (title: String) in
            host.findAll { $0.kind == "button" && host.text(of: $0) == title }.first
        }
        #expect(named("Plain")?.classes.contains("spar-button-plain") == true)
        #expect(
            host.findAll { $0.classes.contains("spar-menu-button") }.first?.classes
                .contains("spar-button-plain") == true)
        #expect(named("Nested bordered")?.classes.contains("spar-button-plain") == false)
        #expect(named("Nested automatic")?.classes.contains("spar-button-plain") == false)
        #expect(host.warnings.isEmpty)
    }

    @Test func aToolbarInsideThePlainStyleKeepsItsBorderlessButtons() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack { Text("Body") }
                .toolbar { Button("Share") {} }
                .buttonStyle(.plain))
        let share = try #require(
            host.findAll { $0.kind == "button" && host.text(of: $0) == "Share" }.first)
        #expect(!share.classes.contains("spar-button-plain"))
    }

    @Test func aBorderLeavesAnElementTheSameSize() throws {
        // The border is an outline, so nothing in what is sent is a padding, border or size.
        let host = HeadlessHost()
        try host.mount(Text("b").border(.field))
        let element = try #require(host.find(text: "b"))
        #expect(element.styles.isEmpty)
    }

    // MARK: Attributes

    @Test func accessibilityAttributesAreProps() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Go") {}.accessibilityHint("Starts the run")
                Text("x").accessibilityHidden()
                Text("y").accessibilityHidden(false)
            })
        let button = try #require(host.find(kind: "button"))
        #expect(button.attributes["aria-description"]?.description == "Starts the run")
        #expect(host.find(text: "x")?.attributes["aria-hidden"]?.description == "true")
        #expect(host.find(text: "y")?.attributes["aria-hidden"] == nil)
        #expect(host.warnings.isEmpty)
    }

    @Test func aLabelOnTextAddsTheImageRole() throws {
        let host = HeadlessHost()
        try host.mount(Text("★★★").accessibilityLabel("Three stars"))
        let element = try #require(host.find(text: "★★★"))
        #expect(element.attributes["aria-label"]?.description == "Three stars")
        #expect(element.attributes["role"]?.description == "img")
    }

    @Test func aLabelOnAStackAddsTheGroupRole() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Text("a"); Text("b")
            }.accessibilityLabel("Pair"))
        let stack = try #require(host.find(kind: "div"))
        #expect(stack.attributes["aria-label"]?.description == "Pair")
        #expect(stack.attributes["role"]?.description == "group")
    }

    @Test func aLabelOnAPaddedViewLabelsThePaddingElement() throws {
        let host = HeadlessHost()
        try host.mount(Text("a").padding().accessibilityLabel("Padded"))
        let wrapper = try #require(host.find(kind: "div"))
        #expect(wrapper.attributes["aria-label"]?.description == "Padded")
        #expect(wrapper.attributes["role"]?.description == "group")
        #expect(host.find(text: "a")?.attributes["aria-label"] == nil)
    }

    @Test func aLabelOnAControlAddsNoRoleAndReplacesItsOwnName() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Go") {}.accessibilityLabel("Start")
                TextField("Name", text: .constant("")).accessibilityLabel("Full name")
                Toggle("On", isOn: .constant(true)).accessibilityLabel("Power")
            })
        let button = try #require(host.find(kind: "button"))
        #expect(button.attributes["aria-label"]?.description == "Start")
        #expect(button.attributes["role"] == nil)
        let field = try #require(host.find(kind: "input"))
        #expect(field.attributes["aria-label"]?.description == "Full name")
        #expect(field.attributes["role"] == nil)
        let toggle = try #require(host.find(role: "switch"))
        #expect(toggle.attributes["aria-label"]?.description == "Power")
        #expect(host.warnings.isEmpty)
    }

    @Test func aLabelKeepsARoleTheElementHas() throws {
        let host = HeadlessHost()
        try host.mount(VStack { Divider().accessibilityLabel("Break") })
        let line = try #require(host.find(role: "separator"))
        #expect(line.attributes["role"]?.description == "separator")
        #expect(line.attributes["aria-label"]?.description == "Break")
    }

    @Test func aLabelOnSeveralElementsIsIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Fragment {
                    Text("a")
                    Text("b")
                }.accessibilityLabel("Both")
            })
        #expect(host.find(text: "a")?.attributes["aria-label"] == nil)
        #expect(host.find(text: "a")?.attributes["role"] == nil)
        #expect(host.find(text: "b")?.attributes["aria-label"] == nil)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("one element") == true)
    }

    @Test func contentThatGrowsToSeveralElementsLosesTheLabel() throws {
        struct Rows: View {
            var count: Int
            var body: some View {
                VStack {
                    Fragment {
                        ForEach(0..<count, id: \.self) { Text("row \($0)") }
                    }.accessibilityLabel("Rows")
                }
            }
        }
        let host = HeadlessHost()
        try host.mount(Rows(count: 1))
        #expect(host.find(text: "row 0")?.attributes["aria-label"]?.description == "Rows")
        try host.update(Rows(count: 2))
        #expect(host.find(text: "row 0")?.attributes["aria-label"] == nil)
        #expect(host.find(text: "row 0")?.attributes["role"] == nil)
        #expect(host.warnings.count == 1)
        // Back to one element: the label returns.
        try host.update(Rows(count: 1))
        #expect(host.find(text: "row 0")?.attributes["aria-label"]?.description == "Rows")
        #expect(host.find(text: "row 0")?.attributes["role"]?.description == "img")
    }

    @Test func aValueOnAnElementWithoutARangeRoleIsIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(Text("3 of 10").accessibilityValue("Three"))
        #expect(host.find(text: "3 of 10")?.attributes["aria-valuetext"] == nil)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("accessibilityValue") == true)
    }

    @Test func aValueOnARangeRoleIsSent() {
        let rendering = ElementRendering(
            description: ElementDescription(
                kind: "div", attributes: ["role": .string("progressbar")]))
        let applied = applyingModifierEffects(
            to: rendering, styles: [:], attributes: ["aria-valuetext": .string("Halfway")])
        #expect(applied.rendering.description.attributes["aria-valuetext"] == .string("Halfway"))
        #expect(applied.warnings.isEmpty)
        for role in ["slider", "meter", "spinbutton"] {
            var other = rendering
            other.description.attributes["role"] = .string(role)
            let result = applyingModifierEffects(
                to: other, styles: [:], attributes: ["aria-valuetext": .string("x")])
            #expect(result.warnings.isEmpty, "\(role)")
        }
    }

    @Test func aValueOnASeparatorNeedsFocus() {
        var rendering = ElementRendering(
            description: ElementDescription(
                kind: "div", attributes: ["role": .string("separator")]))
        let plain = applyingModifierEffects(
            to: rendering, styles: [:], attributes: ["aria-valuetext": .string("x")])
        #expect(plain.warnings.count == 1)
        rendering.description.attributes["tabindex"] = .string("0")
        let focusable = applyingModifierEffects(
            to: rendering, styles: [:], attributes: ["aria-valuetext": .string("x")])
        #expect(focusable.warnings.isEmpty)
    }

    @Test func hidingAFocusableElementWarnsButStillHidesIt() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("Go") {}.accessibilityHidden()
                Toggle("On", isOn: .constant(true)).accessibilityHidden()
                TextField("Name", text: .constant("")).accessibilityHidden()
                Text("fine").accessibilityHidden()
            })
        #expect(host.find(kind: "button")?.attributes["aria-hidden"]?.description == "true")
        // One warning per kind of element: a button and a toggle are both a `button`.
        #expect(host.warnings.count == 2)
        #expect(host.warnings.allSatisfy { $0.contains("accessibilityHidden") })
    }

    @Test func aScrollRegionIsFocusable() {
        let rendering = ElementRendering(
            description: ElementDescription(kind: "div", classes: ["spar-scroll"]))
        let applied = applyingModifierEffects(
            to: rendering, styles: [:], attributes: ["aria-hidden": .string("true")])
        #expect(applied.warnings.count == 1)
        let labelled = applyingModifierEffects(
            to: rendering, styles: [:], attributes: ["aria-label": .string("Notes")])
        #expect(labelled.rendering.description.attributes["role"] == .string("region"))
    }

    @Test func iconsAndImagesTakeTheImageRole() {
        for kind in ["svg", "img"] {
            let rendering = ElementRendering(description: ElementDescription(kind: kind))
            let applied = applyingModifierEffects(
                to: rendering, styles: [:], attributes: ["aria-label": .string("Warning")])
            #expect(applied.rendering.description.attributes["role"] == .string("img"), "\(kind)")
        }
    }

    @Test func theNearestModifierThatIsFurtherOutWins() throws {
        let host = HeadlessHost()
        try host.mount(Text("x").accessibilityLabel("inner").accessibilityLabel("outer"))
        #expect(host.find(text: "x")?.attributes["aria-label"]?.description == "outer")
    }

    @Test func aModifierLabelWinsOverTheControlsOwn() throws {
        let host = HeadlessHost()
        try host.mount(TextField("Name", text: .constant("")).accessibilityLabel("Other"))
        let field = try #require(host.find(kind: "input"))
        #expect(field.attributes["aria-label"]?.description == "Other")
        #expect(field.attributes["placeholder"]?.description == "Name")
    }

    @Test func changingALabelSendsOnlySetProp() throws {
        let host = HeadlessHost()
        try host.mount(Button("Go") {}.accessibilityLabel("one"))
        try host.update(Button("Go") {}.accessibilityLabel("two"))
        #expect(host.lastOps == ["setProp 2 \"aria-label\"=\"two\""])
    }

    @Test func turningALabelOffRemovesIt() throws {
        struct Toggled: View {
            var on: Bool
            var body: some View {
                Text("t").modifier(AccessibilityLabelModifier(label: "L"), when: on)
            }
        }
        let host = HeadlessHost()
        try host.mount(Toggled(on: true))
        #expect(host.find(text: "t")?.attributes["aria-label"]?.description == "L")
        try host.update(Toggled(on: false))
        #expect(host.find(text: "t")?.attributes["aria-label"] == nil)
    }

    // MARK: Help

    @Test func helpIsATooltipAttributeAndTheDescription() throws {
        let host = HeadlessHost()
        try host.mount(Button("Go") {}.help("Starts the run"))
        let button = try #require(host.find(kind: "button"))
        #expect(button.attributes["data-spar-help"]?.description == "Starts the run")
        #expect(button.attributes["aria-description"]?.description == "Starts the run")
        #expect(host.warnings.isEmpty)
    }

    @Test func anAccessibilityHintWinsTheDescriptionWhicheverIsFurtherOut() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Button("A") {}.help("Tip").accessibilityHint("Hint")
                Button("B") {}.accessibilityHint("Hint").help("Tip")
            })
        for button in host.findAll(where: { $0.kind == "button" }) {
            #expect(button.attributes["data-spar-help"]?.description == "Tip")
            #expect(button.attributes["aria-description"]?.description == "Hint")
        }
    }

    @Test func helpOnSeveralElementsIsIgnoredWithAWarning() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Fragment {
                    Text("a")
                    Text("b")
                }.help("Both")
            })
        #expect(host.find(text: "a")?.attributes["data-spar-help"] == nil)
        #expect(host.find(text: "a")?.attributes["aria-description"] == nil)
        #expect(host.warnings.count == 1)
        #expect(host.warnings.first?.contains("one element") == true)
    }

    @Test func changingHelpSendsSetProps() throws {
        let host = HeadlessHost()
        try host.mount(Button("Go") {}.help("one"))
        try host.update(Button("Go") {}.help("two"))
        #expect(
            Set(host.lastOps) == [
                "setProp 2 \"aria-description\"=\"two\"", "setProp 2 \"data-spar-help\"=\"two\"",
            ])
    }

    // MARK: Labels hidden

    @Test func labelsHiddenIsAClassOnTheControlItModifies() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Toggle("Alerts", isOn: .constant(true)).labelsHidden()
                Toggle("Digest", isOn: .constant(true))
            })
        let toggles = host.findAll { $0.classes.contains("spar-toggle") }
        #expect(toggles.count == 2)
        #expect(toggles[0].classes.contains("spar-labels-hidden"))
        #expect(!toggles[1].classes.contains("spar-labels-hidden"))
        #expect(host.warnings.isEmpty)
    }

    @Test func labelsHiddenOnAContainerIsOnTheContainerAndNotTheControls() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Stepper("Copies", value: .constant(1), in: 0...9)
                TextField("Name", text: .constant(""))
            }.labelsHidden())
        let marked = host.findAll { $0.classes.contains("spar-labels-hidden") }
        #expect(marked.count == 1)
        #expect(marked.first?.kind == "div")
        let inside = host.findAll { $0.classes.contains("spar-stepper-title") }
        #expect(inside.count == 1)
        #expect(host.warnings.isEmpty)
    }

    @Test func aHiddenLabelStaysTheControlsName() throws {
        let host = HeadlessHost()
        try host.mount(
            VStack {
                Toggle("Alerts", isOn: .constant(true))
                TextField("Name", text: .constant(""))
                Slider("Volume", value: .constant(0.5), in: 0...1)
                Stepper("Copies", value: .constant(1), in: 0...9)
            }.labelsHidden())
        // The toggle's title is its text, which the class shrinks out of sight and keeps.
        #expect(host.find(role: "switch") != nil)
        #expect(host.find(text: "Alerts") != nil)
        #expect(host.find(kind: "input")?.attributes["aria-label"]?.description == "Name")
        let slider = host.findAll { $0.attributes["type"]?.description == "range" }.first
        #expect(slider?.attributes["aria-label"]?.description == "Volume")
        let stepper = host.findAll { $0.classes.contains("spar-stepper") }.first
        #expect(stepper?.attributes["aria-label"]?.description == "Copies")
    }

    @Test func changingLabelsHiddenSendsOnlyAClass() throws {
        let host = HeadlessHost()
        try host.mount(
            Toggle("Alerts", isOn: .constant(true)).modifier(LabelsHiddenModifier(), when: false))
        try host.update(
            Toggle("Alerts", isOn: .constant(true)).modifier(LabelsHiddenModifier(), when: true))
        #expect(host.lastOps == ["setClass 2 \"spar-toggle spar-labels-hidden\""])
    }
}
