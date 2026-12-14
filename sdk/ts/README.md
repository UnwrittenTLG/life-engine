# The web SDK

The same Zig core compiled to wasm32, with a typed surface over it. There is
nothing to install and nothing to publish.

```
zig build wasm            # zig-out/wasm/life.wasm, a reactor with no entry point
bun sdk/ts/host.ts        # or node
```

`host.ts` is a real host rather than a test. It loads the module, opens a
world, lives thirty years, reads every view back, begins a second life outside
the setting, and runs the parity walk every other binding runs.

## How the structs are read

The binding decodes wasm memory by offset, and the offsets are generated from
the engine's own types into `src/layout.ts` by `zig build ts-layout`. The gate
regenerates that file and diffs it, so a surface change that forgets the web
binding cannot pass. On load the binding also checks every struct's size
against the running module, because a decode against the wrong offsets reads
the wrong field and nobody notices until it is wrong.

## Memory

A wasm module's memory is the only memory there is, so out-parameters need
space inside it. `life_alloc` and `life_free` provide it, and `withScratch`
borrows it for the span of one call and gives it back.

## Reading a value

Scalars come back as numbers, 64 bit fields as bigints, arrays as arrays.
`asFraction` and `asPercent` turn a Q16.16 unit into something to display.
Nothing in the engine branches on a float.

`engine.lineText(lineId)` asks the engine for the words it composed for a line
address, written into a buffer this binding owns.

## What it does not do

Decide anything. A rule here would be a rule in the wrong place.
