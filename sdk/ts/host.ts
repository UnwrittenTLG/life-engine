// A real web host. Not a test: it loads the wasm, opens a world, lives a life
// and reads every view back, so "the web binding works" is a thing that runs
// rather than a thing that is claimed. Run it with bun or node.
import { readFileSync } from "node:fs";
import { load, asPercent, type LabelKind } from "./src/index.js";

let failures = 0;

function check(ok: boolean, what: string): void {
  if (!ok) {
    console.log(`  FAIL ${what}`);
    failures++;
  }
}

const wasm = readFileSync(new URL("../../zig-out/wasm/life.wasm", import.meta.url));
const engine = await load(wasm);

console.log("web host");
check(engine.abiVersion >>> 16 === 0, "the abi major matches");

// The same options as every other host, so the digests can be compared.
const world = engine.create({ seed: 0x5eedn, people: 256 });
try {
  const person = world.beginLife({ region: 1, householdIncomeCents: 300_000 });
  check(person !== 0n, "a life begins");
  check(world.isAlive(person), "the person is alive");

  // Thirty years, a day at a time, which is how a host drives it.
  let day = 0;
  while (day < 365 * 30 && world.isAlive(person)) {
    world.advance(24n * 60n);
    day++;
  }
  const report = world.advance(24n * 60n);
  check(Number(report.minutes) > 0, "a tick reports its minutes");

  const sheet = world.sheet(person);
  check(sheet.person === person, "the sheet is the person asked for");
  check(Number(sheet.age_years) >= 29, "the person aged");
  const given = engine.label("givenName", Number(sheet.given_name));
  check(given.length > 0, "the person has a name");
  check(engine.label("stage", Number(sheet.stage)).length > 0, "the stage has a label");
  console.log(`  ${given} ${engine.label("familyName", Number(sheet.family_name))}, ${sheet.age_years}`);
  console.log(`  mood ${asPercent(Number(sheet.mood))}%, stress ${asPercent(Number(sheet.stress))}%`);

  const money = world.money(person);
  check(Number(money.credit_score) > 0, "there is a credit file");

  const work = world.work(person);
  if (Number(work.occupation_id) > 0) {
    const title = engine.label("occupation", Number(work.occupation_id));
    check(title.length > 0, "the occupation has a title");
    console.log(`  ${title}, $${Number(work.monthly_wage_cents) / 100}/mo`);
  }

  const education = world.education(person);
  check(engine.label("credential", Number(education.credential)).length > 0, "a credential has a label");

  const health = world.health(person);
  check(Number(health.chronic_load) >= 0, "the health view reads");

  const hardship = world.hardship(person);
  if (Number(hardship.hardship) > 0) {
    check(Number(hardship.exit_count) > 0, "a hardship always has a way out");
    console.log(`  ${engine.label("hardship", Number(hardship.hardship))}`);
  }

  const papers = world.papers(person);
  check(Number(papers.permanent) === 1, "somebody born here is permanent");
  check(Number(papers.may_work) === 1, "a citizen may work");
  console.log(`  standing: ${engine.label("status", Number(papers.status))}`);

  const relief = world.relief(person);
  check(Number(relief.count) <= 10, "the relief list is bounded");

  const routes = world.lifeMap(person);
  check(routes.length > 0, "the life map offers a route");
  check(engine.label("lifeState", Number(routes[0]!.destination)).length > 0, "a destination has a label");

  // Somebody who began somewhere else, which is the other half of it.
  const newcomer = world.beginLife({
    region: 1,
    householdIncomeCents: 240_000,
    arrival: { status: 12, origin: 2, ageYears: 19 },
  });
  const theirs = world.papers(newcomer);
  check(Number(theirs.permanent) === 0, "a visa is not permanent");
  check(Number(theirs.departed) === 1, "somebody on their way here is not here yet");
  check(Number(theirs.hours_cap) === 20, "a student's hours are capped");
  console.log(`  newcomer: ${engine.label("status", Number(theirs.status))}, ${engine.label("origin", Number(theirs.origin))}`);

  // The words the engine composes for itself.
  for (const topic of world.topics(person, newcomer)) {
    check(engine.label("topic", Number(topic.topic)).length > 0, "a topic has a label");
    const said = engine.lineText(Number(topic.line_id));
    if (said.length > 0) {
      check(said[0] === said[0]!.toUpperCase(), "a line is a sentence");
      console.log(`  "${said}"`);
    }
  }

  // Every label kind answers, so none of them is a dead export.
  const kinds: LabelKind[] = [
    "stage", "occupation", "hardship", "exit", "lifeState", "credential", "condition",
    "kinship", "topic", "status", "origin", "sponsor", "proceedings", "relief",
    "statusLoss", "afterLeaving",
  ];
  for (const kind of kinds) check(engine.label(kind, 0).length > 0, `${kind} has a label`);

  const save = world.snapshot();
  check(save.length > 0, "a snapshot is bytes");
  check(world.hash() !== 0n, "the world has a digest");
  console.log(`  save is ${save.length} bytes`);
} finally {
  world.destroy();
}

// The parity walk. A deliberately plain sequence every binding runs the same
// way: one world, one life, ten years of days, one digest. If the bindings
// disagree on this, one of them is wrong, and reading the same world through
// four languages is the only way to find out which.
{
  const walk = engine.create({ seed: 0xa11cen, people: 64 });
  try {
    const person = walk.beginLife({ region: 2, householdIncomeCents: 250_000, tenure: 1 });
    for (let day = 0; day < 3650; day++) walk.advance(24n * 60n);
    check(person !== 0n, "the walk began a life");
    console.log(`  digest ${walk.hash().toString(16)}`);
  } finally {
    walk.destroy();
  }
}

console.log(`web host: ${failures} failures`);
if (failures !== 0) process.exit(1);
