/**
 * The Life Engine, as TypeScript sees it. The same Zig core compiled to
 * wasm32, loaded here with a typed surface over it. The binding owns the
 * handle, turns a status into an error, and names the values. Nothing here
 * decides anything; every rule is in the engine.
 *
 * Every struct is decoded by offsets generated from the engine's own types.
 * See layout.ts, which is generated and diffed by the gate.
 */
import { layouts, type Field, type Layout, type LayoutName } from "./layout.js";

export { layouts };
export type { Field, Layout, LayoutName };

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

export const NOBODY = 0n;

interface Exports {
  memory: WebAssembly.Memory;
  life_abi_version(): number;
  life_abi_struct_count(): number;
  life_abi_struct_bytes(index: number): number;
  life_alloc(size: number): number;
  life_free(pointer: number, size: number): void;
  life_world_create(desc: number, out: number): number;
  life_world_destroy(world: number): void;
  life_world_begin_life(world: number, desc: number, out: number): number;
  life_world_advance(world: number, minutes: bigint, out: number): number;
  life_world_report_step(world: number, nanoseconds: bigint): void;
  life_world_now(world: number): bigint;
  life_world_set_focus(world: number, person: bigint): number;
  life_world_set_distance(world: number, person: bigint, distance: number): number;
  life_person_alive(world: number, person: bigint): number;
  life_person_sheet(world: number, person: bigint, out: number): number;
  life_person_money(world: number, person: bigint, out: number): number;
  life_person_work(world: number, person: bigint, out: number): number;
  life_person_education(world: number, person: bigint, out: number): number;
  life_person_health(world: number, person: bigint, out: number): number;
  life_person_hardship(world: number, person: bigint, out: number): number;
  life_person_family(world: number, person: bigint, out: number): number;
  life_person_placement(world: number, person: bigint, out: number): number;
  life_person_standing(world: number, person: bigint, out: number): number;
  life_person_household(world: number, person: bigint, out: number): number;
  life_person_papers(world: number, person: bigint, out: number): number;
  life_person_relief(world: number, person: bigint, out: number): number;
  life_person_depart(world: number, person: bigint, voluntary: number): number;
  life_person_topics(
    world: number,
    speaker: bigint,
    listener: bigint,
    placeKind: number,
    out: number,
    capacity: number,
  ): number;
  life_world_life_map(world: number, person: bigint, out: number, capacity: number): number;
  life_world_snapshot(world: number, out: number, capacity: number, outLen: number): number;
  life_world_hash(world: number, out: number): number;
  life_line_text(lineId: number, out: number, capacity: number): number;
  life_line_max_bytes(): number;
  life_stage_label(id: number): number;
  life_occupation_title(id: number): number;
  life_hardship_label(id: number): number;
  life_exit_label(id: number): number;
  life_life_state_label(id: number): number;
  life_credential_label(id: number): number;
  life_condition_label(id: number): number;
  life_kinship_label(id: number): number;
  life_topic_label(id: number): number;
  life_status_label(id: number): number;
  life_origin_label(id: number): number;
  life_sponsor_label(id: number): number;
  life_proceedings_label(id: number): number;
  life_relief_label(id: number): number;
  life_status_loss_label(id: number): number;
  life_after_leaving_label(id: number): number;
  life_given_name(packed: number): number;
  life_family_name(index: number): number;
}

export type LabelKind =
  | "stage"
  | "occupation"
  | "hardship"
  | "exit"
  | "lifeState"
  | "credential"
  | "condition"
  | "kinship"
  | "topic"
  | "status"
  | "origin"
  | "sponsor"
  | "proceedings"
  | "relief"
  | "statusLoss"
  | "afterLeaving"
  | "givenName"
  | "familyName";

/**
 * A decoded struct. Scalars come back as numbers, 64 bit fields as bigints,
 * and arrays as arrays of whichever of those their element is.
 */
export type Decoded<T extends LayoutName> = Record<
  keyof (typeof layouts)[T]["fields"],
  number | bigint | number[] | bigint[]
>;

/**
 * A life that does not begin in the setting. The person is born abroad and
 * arrives at the age named, which is when their standing here starts mattering.
 */
export interface Arrival {
  status: number;
  origin?: number;
  sponsor?: number;
  ageYears?: number;
  fearsReturn?: boolean;
}

export interface WorldOptions {
  seed: bigint;
  people?: number;
  edges?: number;
  episodes?: number;
  households?: number;
  timeline?: number;
  events?: number;
  inputLog?: number;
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
  // The generated table and the running engine must agree byte for byte, or a
  // decode reads the wrong field and nobody notices until it is wrong.
  const names = Object.keys(layouts) as LayoutName[];
  for (let i = 0; i < names.length; i++) {
    const expected = layouts[names[i]!]!.bytes;
    const actual = exports.life_abi_struct_bytes(i);
    if (expected !== actual) {
      throw new LifeError(-1, `${names[i]} is ${actual} bytes in the engine and ${expected} in this binding`);
    }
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

  label(kind: LabelKind, value: number): string {
    const e = this.exports;
    const at: Record<LabelKind, (id: number) => number> = {
      stage: e.life_stage_label,
      occupation: e.life_occupation_title,
      hardship: e.life_hardship_label,
      exit: e.life_exit_label,
      lifeState: e.life_life_state_label,
      credential: e.life_credential_label,
      condition: e.life_condition_label,
      kinship: e.life_kinship_label,
      topic: e.life_topic_label,
      status: e.life_status_label,
      origin: e.life_origin_label,
      sponsor: e.life_sponsor_label,
      proceedings: e.life_proceedings_label,
      relief: e.life_relief_label,
      statusLoss: e.life_status_loss_label,
      afterLeaving: e.life_after_leaving_label,
      givenName: e.life_given_name,
      familyName: e.life_family_name,
    };
    return this.readString(at[kind](value));
  }

  /** What somebody actually says, which the engine composes for itself. */
  lineText(lineId: number): string {
    const capacity = this.exports.life_line_max_bytes();
    const buffer = this.exports.life_alloc(capacity);
    if (buffer === 0) return "";
    try {
      this.exports.life_line_text(lineId, buffer, capacity);
      return this.readString(buffer);
    } finally {
      this.exports.life_free(buffer, capacity);
    }
  }

  /** Opens a world. Close it with `destroy` when the save is done with. */
  create(options: WorldOptions): World {
    const descBytes = layouts.WorldDesc.bytes;
    const desc = this.exports.life_alloc(descBytes);
    const out = this.exports.life_alloc(4);
    if (desc === 0 || out === 0) throw new LifeError(-2, "out of memory");
    try {
      new Uint8Array(this.exports.memory.buffer, desc, descBytes).fill(0);
      // Only what the caller set. A zero means the engine's own default, so
      // the defaults live in one place rather than being restated here and
      // drifting from the engine's.
      const fields: Record<string, number | bigint | boolean> = { seed: options.seed };
      if (options.people !== undefined) fields.people = options.people;
      if (options.edges !== undefined) fields.edges = options.edges;
      if (options.episodes !== undefined) fields.episodes = options.episodes;
      if (options.households !== undefined) fields.households = options.households;
      if (options.timeline !== undefined) fields.timeline = options.timeline;
      if (options.events !== undefined) fields.events = options.events;
      if (options.inputLog !== undefined) fields.input_log = options.inputLog;
      this.write("WorldDesc", desc, fields);
      this.check(this.exports.life_world_create(desc, out));
      return new World(this, this.exports, this.view().getUint32(out, true));
    } finally {
      this.exports.life_free(desc, descBytes);
      this.exports.life_free(out, 4);
    }
  }

  check(status: number): void {
    if (status !== 0) throw new LifeError(status, statusText[status] ?? "unknown");
  }

  view(): DataView {
    return new DataView(this.exports.memory.buffer);
  }

  readString(pointer: number): string {
    const memory = new Uint8Array(this.exports.memory.buffer);
    let end = pointer;
    while (memory[end] !== 0) end += 1;
    return new TextDecoder().decode(memory.subarray(pointer, end));
  }

  /** Reads one struct out of wasm memory, by the engine's own offsets. */
  read<T extends LayoutName>(name: T, pointer: number): Decoded<T> {
    const layout: Layout = layouts[name];
    const view = this.view();
    const out: Record<string, number | bigint | number[] | bigint[]> = {};
    for (const [field, shape] of Object.entries(layout.fields)) {
      const at = pointer + shape.offset;
      if (shape.length === 0) {
        out[field] = readOne(view, at, shape.kind);
        continue;
      }
      const stride = widthOf(shape.kind);
      const values: (number | bigint)[] = [];
      for (let i = 0; i < shape.length; i++) values.push(readOne(view, at + i * stride, shape.kind));
      out[field] = values as number[] | bigint[];
    }
    return out as Decoded<T>;
  }

  /** Writes named fields of one struct into wasm memory, leaving the rest. */
  write<T extends LayoutName>(name: T, pointer: number, values: Record<string, number | bigint | boolean>): void {
    const layout: Layout = layouts[name];
    const view = this.view();
    for (const [field, value] of Object.entries(values)) {
      const shape = layout.fields[field];
      if (shape === undefined) throw new LifeError(-1, `${name} has no field ${field}`);
      writeOne(view, pointer + shape.offset, shape.kind, value);
    }
  }

  /** Borrows scratch memory for the span of one call. */
  withScratch<T>(bytes: number, body: (pointer: number) => T): T {
    const pointer = this.exports.life_alloc(bytes);
    if (pointer === 0) throw new LifeError(-2, "out of memory");
    try {
      new Uint8Array(this.exports.memory.buffer, pointer, bytes).fill(0);
      return body(pointer);
    } finally {
      this.exports.life_free(pointer, bytes);
    }
  }
}

function widthOf(kind: Field["kind"]): number {
  switch (kind) {
    case "u8":
    case "i8":
      return 1;
    case "u16":
    case "i16":
      return 2;
    case "u32":
    case "i32":
      return 4;
    default:
      return 8;
  }
}

function readOne(view: DataView, at: number, kind: Field["kind"]): number | bigint {
  switch (kind) {
    case "u8":
      return view.getUint8(at);
    case "i8":
      return view.getInt8(at);
    case "u16":
      return view.getUint16(at, true);
    case "i16":
      return view.getInt16(at, true);
    case "u32":
      return view.getUint32(at, true);
    case "i32":
      return view.getInt32(at, true);
    case "u64":
      return view.getBigUint64(at, true);
    default:
      return view.getBigInt64(at, true);
  }
}

function writeOne(view: DataView, at: number, kind: Field["kind"], value: number | bigint | boolean): void {
  const n = typeof value === "boolean" ? (value ? 1 : 0) : value;
  switch (kind) {
    case "u8":
      return view.setUint8(at, Number(n));
    case "i8":
      return view.setInt8(at, Number(n));
    case "u16":
      return view.setUint16(at, Number(n), true);
    case "i16":
      return view.setInt16(at, Number(n), true);
    case "u32":
      return view.setUint32(at, Number(n), true);
    case "i32":
      return view.setInt32(at, Number(n), true);
    case "u64":
      return view.setBigUint64(at, BigInt(n), true);
    default:
      return view.setBigInt64(at, BigInt(n), true);
  }
}

/** One world, which is one save. Close it with `destroy`. */
export class World {
  constructor(
    private readonly engine: Engine,
    private readonly exports: Exports,
    private handle: number,
  ) {}

  destroy(): void {
    if (this.handle !== 0) {
      this.exports.life_world_destroy(this.handle);
      this.handle = 0;
    }
  }

  beginLife(
    options: { region?: number; householdIncomeCents?: number; tenure?: number; arrival?: Arrival } = {},
  ): bigint {
    const descBytes = layouts.BirthDesc.bytes;
    return this.engine.withScratch(descBytes + 8, (scratch) => {
      const out = scratch + descBytes;
      this.engine.write("BirthDesc", scratch, {
        mother: NOBODY,
        father: NOBODY,
        region: options.region ?? 1,
        household_income_cents: options.householdIncomeCents ?? 280_000,
        tenure: options.tenure ?? 1,
        synthesise_parents: 1,
        arrival_status: options.arrival?.status ?? 0,
        arrival_origin: options.arrival?.origin ?? 0,
        arrival_sponsor: options.arrival?.sponsor ?? 0,
        arrival_age_years: options.arrival?.ageYears ?? 0,
        arrival_fears_return: options.arrival?.fearsReturn ?? false,
        begins_outside: options.arrival !== undefined,
      });
      this.engine.check(this.exports.life_world_begin_life(this.handle, scratch, out));
      return this.engine.view().getBigUint64(out, true);
    });
  }

  /**
   * Advances by whole in-game minutes. Hand the measured cost back with
   * `reportStep` so the engine can thin the distance when a step runs long.
   */
  advance(minutes: bigint): Decoded<"TickReport"> {
    return this.engine.withScratch(layouts.TickReport.bytes, (scratch) => {
      this.exports.life_world_advance(this.handle, minutes, scratch);
      return this.engine.read("TickReport", scratch);
    });
  }

  reportStep(nanoseconds: bigint): void {
    this.exports.life_world_report_step(this.handle, nanoseconds);
  }

  now(): bigint {
    return this.exports.life_world_now(this.handle);
  }

  setFocus(person: bigint): void {
    this.engine.check(this.exports.life_world_set_focus(this.handle, person));
  }

  setDistance(person: bigint, distance: number): void {
    this.engine.check(this.exports.life_world_set_distance(this.handle, person, distance));
  }

  isAlive(person: bigint): boolean {
    return this.exports.life_person_alive(this.handle, person) !== 0;
  }

  private viewOf<T extends LayoutName>(
    name: T,
    call: (world: number, person: bigint, out: number) => number,
    person: bigint,
  ): Decoded<T> {
    return this.engine.withScratch(layouts[name].bytes, (scratch) => {
      this.engine.check(call(this.handle, person, scratch));
      return this.engine.read(name, scratch);
    });
  }

  sheet(person: bigint) {
    return this.viewOf("Sheet", this.exports.life_person_sheet, person);
  }
  money(person: bigint) {
    return this.viewOf("MoneyView", this.exports.life_person_money, person);
  }
  work(person: bigint) {
    return this.viewOf("WorkView", this.exports.life_person_work, person);
  }
  education(person: bigint) {
    return this.viewOf("EducationView", this.exports.life_person_education, person);
  }
  health(person: bigint) {
    return this.viewOf("HealthView", this.exports.life_person_health, person);
  }
  /** Where somebody stands against a hardship, and every way out of it. */
  hardship(person: bigint) {
    return this.viewOf("HardshipView", this.exports.life_person_hardship, person);
  }
  family(person: bigint) {
    return this.viewOf("FamilyView", this.exports.life_person_family, person);
  }
  placement(person: bigint) {
    return this.viewOf("PlacementView", this.exports.life_person_placement, person);
  }
  standing(person: bigint) {
    return this.viewOf("StandingView", this.exports.life_person_standing, person);
  }
  household(person: bigint) {
    return this.viewOf("HouseholdView", this.exports.life_person_household, person);
  }
  /** Who is permitted to be here, on what terms and for how long. */
  papers(person: bigint) {
    return this.viewOf("PapersView", this.exports.life_person_papers, person);
  }
  /** Everything available to somebody facing removal, with what each costs. */
  relief(person: bigint) {
    return this.viewOf("ReliefView", this.exports.life_person_relief, person);
  }

  /** Leaving, either way. Voluntary avoids the longest bar on returning. */
  depart(person: bigint, voluntary: boolean): void {
    this.engine.check(this.exports.life_person_depart(this.handle, person, voluntary ? 1 : 0));
  }

  lifeMap(person: bigint, limit = 32): Decoded<"RouteView">[] {
    const stride = layouts.RouteView.bytes;
    return this.engine.withScratch(stride * limit, (scratch) => {
      const count = this.exports.life_world_life_map(this.handle, person, scratch, limit);
      const out: Decoded<"RouteView">[] = [];
      for (let i = 0; i < count; i++) out.push(this.engine.read("RouteView", scratch + i * stride));
      return out;
    });
  }

  topics(speaker: bigint, listener: bigint, placeKind = 0, limit = 8): Decoded<"TopicView">[] {
    const stride = layouts.TopicView.bytes;
    return this.engine.withScratch(stride * limit, (scratch) => {
      const count = this.exports.life_person_topics(this.handle, speaker, listener, placeKind, scratch, limit);
      const out: Decoded<"TopicView">[] = [];
      for (let i = 0; i < count; i++) out.push(this.engine.read("TopicView", scratch + i * stride));
      return out;
    });
  }

  /** The save, as bytes. The host owns the file: the engine does no file IO. */
  snapshot(): Uint8Array {
    const needed = this.engine.withScratch(4, (scratch) => {
      this.exports.life_world_snapshot(this.handle, 0, 0, scratch);
      return this.engine.view().getUint32(scratch, true);
    });
    return this.engine.withScratch(needed + 4, (scratch) => {
      const written = scratch + needed;
      this.engine.check(this.exports.life_world_snapshot(this.handle, scratch, needed, written));
      const length = this.engine.view().getUint32(written, true);
      return new Uint8Array(new Uint8Array(this.exports.memory.buffer, scratch, length));
    });
  }

  /** A stable digest of the whole state, which two worlds that agree agree on. */
  hash(): bigint {
    return this.engine.withScratch(8, (scratch) => {
      this.engine.check(this.exports.life_world_hash(this.handle, scratch));
      return this.engine.view().getBigUint64(scratch, true);
    });
  }
}
