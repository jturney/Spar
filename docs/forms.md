# Forms

`SparForms` is a plugin module (`docs/plugins.md`): currency, percent, number and date fields, and forms that validate them.
An app imports `SparForms` and lists the plugin in `App.plugins`:

```swift
import SparForms
import SparUI

@main
struct BudgetApp: App {
    static var plugins: [any FrameworkPlugin.Type] { [FormsPlugin.self] }
    var body: some Scene { WindowGroup("Budget") { BudgetView() } }
}
```

## Fields

```swift
Form(isValid: $canSave, showsAllMessages: triedToSave) {
    CurrencyField("Monthly budget", value: $budget, currency: "USD")
        .validate { $0 == nil ? "Enter a budget" : nil }
    PercentField("Growth rate", value: $rate)
        .validate { ($0 ?? 0) > 1 ? "At most 100%" : nil }
    DateField("Start date", value: $start)
    NumberField("Copies", value: $copies, in: 1...50).step(1)
}
```

| Field | Value | Shows |
| --- | --- | --- |
| `CurrencyField` | `Decimal?` | The amount in the currency's format: `$12,500.50`, `12.500,50 €`, `￥12,500` |
| `PercentField` | `Decimal?`, the fraction: `0.0525` | The percentage: `5.25%` |
| `NumberField` | `Int?`, `Int64?` or `Decimal?` | A plain number: `12,500.5` |
| `DateField` | `CalendarDate?` | The browser's date picker |

- Values are exact: `Decimal` is Foundation's, never `Double`, and `nil` means the field is empty.
  `SparForms` re-exports the Foundation it takes `Decimal` from: `FoundationEssentials` in Wasm, which keeps the rest of Foundation out of the binary, and `Foundation` on macOS.
- The currency's ISO 4217 code sets its symbol and how many decimals it takes: two for USD, none for JPY.
  A percent takes two decimals unless `.decimals(_:)` says otherwise.
- Negative values are refused unless the field says `.allowsNegative()`.
- `CalendarDate` is a day on the calendar, with no time and no time zone, so it can't move a day when read elsewhere.
  It's written `YYYY-MM-DD` in JSON and in the date input.

## Number fields

`NumberField(_:value:in:)` is for a number that is not money or a percentage: a count, a weight, an offset.
Its value is `Int`, `Int64` or `Decimal`, which conform to `NumberFieldValue`; `Double` does not, so the value is always exact.
The types conform through `NumericTextConvertible`, the protocol `Slider` and `Stepper` take their values through, so a number is read from and written to the page as plain decimal text and never passes through a `Double`.

```swift
NumberField("Quantity", value: $quantity, in: 1...99)
NumberField("Weight", value: $weight, in: 0...500).decimals(1...3).step(0.5).grouping(false)
```

- `in:` bounds the value.
  The field does not refuse what the user types, since `5` on the way to `50` is below a minimum of 10; when the user leaves the field, Swift brings a value outside the range to the nearest bound and sends the bound back to the page.
  The clamp is in Swift, so it holds in headless tests, and the page's echo guard applies as for any value the app changes.
- Negative numbers follow the range: a lower bound of zero or more leaves out the minus key, and any other range, or none, allows it.
  There is no `allowsNegative()` here, because a second switch could contradict the range.
- `.decimals(_:)` takes the most digits the user may type and the fewest a finished value shows, so `2...2` always shows cents and the default `0...2` shows `1.5` and `1.25`.
  Whole-number types take no decimals and ignore it, and their input asks for the digits keypad.
- `.grouping(_:)` turns the locale's thousands separator on, the default, or off.
- `.step(_:)` makes the Up and Down keys add and subtract the step, exactly, in the page.
  It draws no buttons: a `Stepper` beside the field gives those.
- Units and compact notation are not offered; a unit is a `Text` beside the field.
- `.validate` and the form's validity work as for the other fields.
- A number too large for `Int` reads as empty.

## Secrets

`SecureField(_:text:contentType:)`, in core, is write-only to the page.
What the user types reaches the binding, and nothing else of it leaves.
The runtime never sends a non-empty value to the page, so the text is not in a patch frame, the string table or a server's replay log; the only value it sends is the empty string, to clear the field.
The element description holds a digest of the binding's text, not the text, so the runtime can tell what the user typed from what the app set.
Text the app puts in the binding does not show in the field, and in development the runtime warns once for the field, naming its prompt and not the text.
The graph inspector shows no values at all, and no warning, render record or report of a message that isn't valid repeats a message's own text.

The one place the secret travels is the `input` message the page sends to Swift for each edit.
Over a server it passes through the server, and it sits in the page's queue of recent messages (up to 1,000, `docs/protocol.md`).
Run a server behind TLS, as `docs/server.md` says.
Sending only when the field loses focus would shrink that, but it would break a live binding, such as a disabled Sign In button.

`TextField` takes the same `contentType:` (`.username`, `.oneTimeCode`, and the others), which sets `autocomplete` so a password manager in a browser can recognize the field.
`.none` writes `autocomplete="off"`.
The desktop web views ignore it.
`SecureField` has no button that shows the text: the engines' own reveal buttons are hidden, so every host behaves the same.

## Formatting as the user types

A number field formats in the page, on every keystroke, so the cursor never waits on Swift:

- The text is reduced to what the user typed: digits, one decimal separator and, if allowed, a minus sign; anything else, such as grouping, symbols or the letters of a paste, is dropped.
  Digits past the currency's or percent's decimals are dropped too.
- It's shown in the locale's format with `Intl.NumberFormat`, and the cursor goes back after the same number of digits, decimal separators and minus signs it followed before.
  So typing or deleting in the middle of `$12,500` keeps the cursor where the user is typing.
- Backspace just after a grouping separator or symbol deletes the digit before it, and Delete just before one deletes the digit after it.
- Leaving the field shows the value finished: a currency with all its minor units (`$12.00`), a percent without trailing zeros.

The page reports only the canonical value to Swift: plain digits with `.` and `-` (`12500.5`), which for a percent is the fraction (`0.0525`).
Swift sends a value back only when the app changes it, not when the binding changes because the user typed, so a late answer can't overwrite newer typing.

## Locale

A field formats and parses for the user's locale: in the browser, the page's language; on desktop, the system's language and region, which the host gives the page as the root's `data-spar-locale`, since WebKit's language alone can miss a region's formats.
`.formLocale("de-DE")` sets the locale for the fields inside a view instead.

## Validation

- `.validate { value -> String? }` gives a field a rule: a pure function of its value, returning a message when the value is wrong and `nil` when it's fine.
- A field shows its message once the user has edited it and moved on, or when its form's `showsAllMessages` is true, as after a failed attempt to save; an empty form doesn't open covered in errors.
- The message is the input's accessible description (`aria-describedby`), and the input is marked `aria-invalid` while it has one.
- Each field keeps a line for its message below it, empty when there's none, so a message appearing never moves what's below it, such as the button the user is pressing.
- `Form` collects each field's current error, as a field appears, changes and leaves, and writes `isValid` after the update in which validity changed, never while views render.
- `.labelsHidden()` on a field, or on a view that holds fields, hides each field's label: it is clipped to a point and leaves the field's layout, so a field in a table row is its input and its message line, and nothing more.
- The hidden label is still the `label` element tied to the input, so it stays the input's accessible name.
- A field with its label hidden does not reserve its message line, nor the gap above it, so with no message it is exactly its input's height, and a row of a table holding one is the control height.
- When a message appears the line and its gap appear too and the field grows to show it; this layout shift is accepted for hidden-label fields only, and a field with its label showing keeps reserving the line.

## The renderer

`Renderer/src/plugins/forms.ts` defines the elements `forms/number` (currency, percent and decimal) and `forms/date`, each a label, an input and a message built inside the element.
A number field is the `forms/number` element with `format="decimal"`.
Its attributes are `decimals` (the most digits), `min-decimals`, `grouping` (`"false"` to turn it off), `step` (plain decimal text; arrow keys step only when it is present) and `negative`, beside `label`, `message` and `locale`.
It is a text input, not `type="number"`, whose parsing and display ignore the locale.
`aria-valuemin` and `aria-valuemax` are not valid on a text box, so a range is stated to the user only through `.validate`.
The formatting rules are in `Renderer/src/forms/number-format.ts`, tested on their own in `Renderer/test/forms.test.ts`; the FormDemo browser tests type into real fields in both engines.
