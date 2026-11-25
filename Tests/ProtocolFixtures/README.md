# Protocol fixtures

Binary patch frames and their expected decoded form.
The Swift tests (`SparProtocolTests`) and the TypeScript renderer tests both read these files, so the two decoders are held to the same results.

The files are generated from the cases in `Tests/SparProtocolTests/FixtureCases.swift`, and a Swift test fails if any file here differs from what the codec produces.
After an intended change, regenerate them and review the diff:

```
SPAR_REGENERATE_FIXTURES=1 swift test --filter FixtureTests
```

## Format

Each case is a pair of files with the same name: `<name>.bin` holds exactly one frame, and `<name>.json` holds what decoding it must produce.
The JSON has a `description` and either `ops`, the decoded ops in order, or `error`, the error decoding must report.

```text
{ "description": "...", "ops": [ { "op": "create", "node": 2, "kind": 1 } ] }
{ "description": "...", "error": { "code": "unknownOp", "offset": 10 } }
```

Each op is an object whose `op` is the op name from `docs/protocol.md`, followed by its fields in wire order:

| `op` | Fields |
| --- | --- |
| `defineString` | `sid`, `value` (the string) |
| `create` | `node`, `kind` (sid) |
| `createText`, `setText` | `node`, `text` (sid) |
| `setProp`, `setStyle` | `node`, `key` (sid), `value` (a value object) |
| `setClass` | `node`, `classes` (sid) |
| `insert` | `parent`, `child`, `before` |
| `remove` | `node` |
| `listen` | `node`, `event` (sid), `handler` |
| `unlisten` | `node`, `event` (sid) |
| `call` | `node`, `method` (sid), `args` (an array of value objects) |
| `setInputValue` | `node`, `value` (sid), `seq` |

A value object has a `type` and its data:

| `type` | Data |
| --- | --- |
| `null` | none |
| `bool` | `value`, `true` or `false` |
| `int` | `value`, a JSON integer |
| `float` | `bits`, the IEEE 754 bit pattern as 16 lowercase hex digits, so NaN payloads and `-0` survive |
| `string` | `sid` |

Every number in these files is within 2^53 − 1, so `JSON.parse` reads each one exactly.
