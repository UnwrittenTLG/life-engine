/**
 * The Life Engine, as TypeScript sees it. The same Zig core compiled to
 * wasm32, loaded here with a typed surface over it. The binding owns the
 * handle, turns a status into an error, and names the values. Nothing here
 * decides anything; every rule is in the engine.
 */

export const ABI_MAJOR = 0;

/** Q16.16 in the unit interval, as the engine holds it. */
export type Unit = number;

/** Only for display. Nothing in the engine branches on a float. */
export const asFraction = (unit: Unit): number => unit / 65536;
export const asPercent = (unit: Unit): number => Math.round((unit / 65536) * 100);

export class LifeError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
    this.name = "LifeError";
  }
}

const statusText: Record<number, string> = {
  [-1]: "invalid",
  [-2]: "out of memory",
  [-3]: "not found",
  [-4]: "not permitted",
  [-5]: "full",
  [-6]: "again",
  [-7]: "unsupported",
};

interface Exports {
  memory: WebAssembly.Memory;
  life_abi_version(): number;
  life_world_create(desc: number, out: number): number;
  life_world_destroy(world: number): void;
  life_world_begin_life(world: number, desc: number, out: number): number;
  life_world_advance(world: number, minutes: bigint, out: number): number;
  life_world_report_step(world: number, nanoseconds: bigint): void;
  life_person_alive(world: number, person: bigint): number;
  life_person_sheet(world: number, person: bigint, out: number): number;
  life_person_money(world: number, person: bigint, out: number): number;
  life_person_work(world: number, person: bigint, out: number): number;
  life_person_hardship(world: number, person: bigint, out: number): number;
  life_world_life_map(world: number, person: bigint, out: number, capacity: number): number;
  life_world_snapshot(world: number, out: number, capacity: number, outLen: number): number;
  life_world_hash(world: number, out: number): number;
  life_abi_struct_count(): number;
  life_abi_struct_bytes(index: number): number;
  life_stage_label(stage: number): number;
  life_occupation_title(id: number): number;
  life_hardship_label(id: number): number;
  life_exit_label(id: number): number;
  life_life_state_label(id: number): number;
  life_alloc?(size: number): number;
}

export interface Sheet {
  person: bigint;
  alive: boolean;
  stage: number;
  ageYears: number;
  ageMonths: number;
  region: number;
  household: number;
  needsPressing: number;
  relationships: number;
  memories: number;
  milestones: number;
  mood: Unit;
  stress: Unit;
  isolation: Unit;
}

export interface Money {
  liquidCents: bigint;
  debtCents: bigint;
  netWorthCents: bigint;
  creditScore: number;
}

/** Where somebody stands against a hardship, and every way out of it. */
export interface Hardship {
  hardship: number;
  monthsIn: number;
  workingExit: number;
  monthsUntilCompounding: number;
  exits: number[];
}

export interface Route {
  destination: number;
  totalMonths: number;
  totalMoneyCents: bigint;
  forgoneIncomeCents: bigint;
  riskBps: number;
  obstacle: number;
}

/**
 * Loads the engine. `source` is the wasm module `zig build targets` produces
 * for wasm32-freestanding.
 */
export async function load(source: BufferSource | Response | URL): Promise<Engine> {
  const bytes =
    source instanceof URL
      ? await (await fetch(source)).arrayBuffer()
      : source instanceof Response
        ? await source.arrayBuffer()
        : source;
  const { instance } = await WebAssembly.instantiate(bytes as BufferSource, {});
  const exports = instance.exports as unknown as Exports;

  const version = exports.life_abi_version();
  if (version >>> 16 !== ABI_MAJOR) {
    throw new LifeError(-1, `the engine's abi major is ${version >>> 16}, this binding expects ${ABI_MAJOR}`);
  }
  return new Engine(exports);
}

export class Engine {
  constructor(private readonly exports: Exports) {}

  get abiVersion(): number {
    return this.exports.life_abi_version();
  }

  /** The struct table, so a host can assert layout at load rather than trust it. */
  structBytes(index: number): number {
    return this.exports.life_abi_struct_bytes(index);
  }

  label(kind: "stage" | "hardship" | "exit" | "lifeState", value: number): string {
    const pointer =
      kind === "stage"
        ? this.exports.life_stage_label(value)
        : kind === "hardship"
          ? this.exports.life_hardship_label(value)
          : kind === "exit"
            ? this.exports.life_exit_label(value)
            : this.exports.life_life_state_label(value);
    return this.readString(pointer);
  }

  occupationTitle(id: number): string {
    return this.readString(this.exports.life_occupation_title(id));
  }

  private readString(pointer: number): string {
    const memory = new Uint8Array(this.exports.memory.buffer);
    let end = pointer;
    while (memory[end] !== 0) end += 1;
    return new TextDecoder().decode(memory.subarray(pointer, end));
  }

  check(status: number): void {
    if (status !== 0) throw new LifeError(status, statusText[status] ?? "unknown");
  }
}
