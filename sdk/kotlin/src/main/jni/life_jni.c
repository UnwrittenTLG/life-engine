/* The JNI layer. It owns no logic and knows no Kotlin type: every function
 * hands back primitives, and the field mapping lives in Life.kt where the
 * compiler checks it. If a rule ever appears in this file, it belongs in the
 * engine and this file is a defect. */
#include <jni.h>
#include <stdlib.h>
#include <string.h>
#include "life.h"

#define WORLD(h) ((life_world *)(intptr_t)(h))

static jlongArray longs(JNIEnv *env, const jlong *values, jsize count) {
  jlongArray out = (*env)->NewLongArray(env, count);
  if (out == NULL) return NULL;
  (*env)->SetLongArrayRegion(env, out, 0, count, values);
  return out;
}

static jstring text(JNIEnv *env, const char *value) {
  return (*env)->NewStringUTF(env, value == NULL ? "" : value);
}

JNIEXPORT jint JNICALL Java_engine_life_World_abiVersion(JNIEnv *env, jclass self) {
  (void)env; (void)self;
  return (jint)life_abi_version();
}

JNIEXPORT jlong JNICALL Java_engine_life_World_nativeCreate(JNIEnv *env, jclass self,
                                                           jlong seed, jint people) {
  (void)env; (void)self;
  life_world_desc desc;
  memset(&desc, 0, sizeof desc);
  desc.seed = (uint64_t)seed;
  desc.people = (uint32_t)people;
  life_world *world = NULL;
  if (life_world_create(&desc, &world) != LIFE_OK) return 0;
  return (jlong)(intptr_t)world;
}

JNIEXPORT void JNICALL Java_engine_life_World_nativeDestroy(JNIEnv *env, jobject self, jlong handle) {
  (void)env; (void)self;
  life_world_destroy(WORLD(handle));
}

JNIEXPORT jlong JNICALL Java_engine_life_World_nativeBeginLife(
    JNIEnv *env, jobject self, jlong handle, jint region, jint income, jint tenure,
    jint arrival_status, jint arrival_origin, jint arrival_sponsor, jint arrival_age_years,
    jboolean fears_return, jboolean begins_outside) {
  (void)env; (void)self;
  life_birth_desc desc;
  memset(&desc, 0, sizeof desc);
  desc.mother = LIFE_NOBODY;
  desc.father = LIFE_NOBODY;
  desc.region = (uint16_t)region;
  desc.household_income_cents = (uint32_t)income;
  desc.tenure = (uint8_t)tenure;
  desc.synthesise_parents = 1;
  desc.arrival_status = (uint8_t)arrival_status;
  desc.arrival_origin = (uint8_t)arrival_origin;
  desc.arrival_sponsor = (uint8_t)arrival_sponsor;
  desc.arrival_age_years = (uint8_t)arrival_age_years;
  desc.arrival_fears_return = fears_return ? 1 : 0;
  desc.begins_outside = begins_outside ? 1 : 0;
  life_person person = LIFE_NOBODY;
  if (life_world_begin_life(WORLD(handle), &desc, &person) != LIFE_OK) return (jlong)LIFE_NOBODY;
  return (jlong)person;
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeAdvance(JNIEnv *env, jobject self,
                                                                 jlong handle, jlong minutes) {
  (void)self;
  life_tick_report report;
  memset(&report, 0, sizeof report);
  life_world_advance(WORLD(handle), (uint64_t)minutes, &report);
  jlong values[9] = {(jlong)report.minutes, report.days,          report.months,
                     report.fine_people,    report.coarse_people,  report.deaths,
                     report.births,         report.events_dropped, report.degrade};
  return longs(env, values, 9);
}

JNIEXPORT void JNICALL Java_engine_life_World_nativeReportStep(JNIEnv *env, jobject self,
                                                              jlong handle, jlong nanoseconds) {
  (void)env; (void)self;
  life_world_report_step(WORLD(handle), (uint64_t)nanoseconds);
}

JNIEXPORT jboolean JNICALL Java_engine_life_World_nativeAlive(JNIEnv *env, jobject self,
                                                             jlong handle, jlong person) {
  (void)env; (void)self;
  return life_person_alive(WORLD(handle), (life_person)person) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jlong JNICALL Java_engine_life_World_nativeNow(JNIEnv *env, jobject self, jlong handle) {
  (void)env; (void)self;
  return (jlong)life_world_now(WORLD(handle));
}

JNIEXPORT void JNICALL Java_engine_life_World_nativeSetFocus(JNIEnv *env, jobject self,
                                                            jlong handle, jlong person) {
  (void)env; (void)self;
  life_world_set_focus(WORLD(handle), (life_person)person);
}

JNIEXPORT void JNICALL Java_engine_life_World_nativeSetDistance(JNIEnv *env, jobject self,
                                                               jlong handle, jlong person,
                                                               jint distance) {
  (void)env; (void)self;
  life_world_set_distance(WORLD(handle), (life_person)person, (uint8_t)distance);
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeSheet(JNIEnv *env, jobject self,
                                                               jlong handle, jlong person) {
  (void)self;
  life_sheet sheet;
  memset(&sheet, 0, sizeof sheet);
  if (life_person_sheet(WORLD(handle), (life_person)person, &sheet) != LIFE_OK) return NULL;
  jlong values[16] = {(jlong)sheet.person,
                      sheet.alive ? 1 : 0,
                      sheet.stage,
                      sheet.age_years,
                      sheet.age_months,
                      sheet.region,
                      sheet.household,
                      sheet.given_name,
                      sheet.family_name,
                      sheet.needs_pressing,
                      sheet.relationships,
                      sheet.memories,
                      (jlong)sheet.milestones,
                      sheet.mood,
                      sheet.stress,
                      sheet.isolation};
  return longs(env, values, 16);
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeMoney(JNIEnv *env, jobject self,
                                                               jlong handle, jlong person) {
  (void)self;
  life_money money;
  memset(&money, 0, sizeof money);
  if (life_person_money(WORLD(handle), (life_person)person, &money) != LIFE_OK) return NULL;
  jlong values[7] = {money.liquid_cents,        money.debt_cents,
                     money.net_worth_cents,     money.month_income_cents,
                     money.month_expense_cents, money.credit_score,
                     money.coverage};
  return longs(env, values, 7);
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeWork(JNIEnv *env, jobject self,
                                                              jlong handle, jlong person) {
  (void)self;
  life_work work;
  memset(&work, 0, sizeof work);
  if (life_person_work(WORLD(handle), (life_person)person, &work) != LIFE_OK) return NULL;
  jlong values[6] = {work.occupation_id, work.monthly_wage_cents, work.hours_per_week,
                     work.months_in_role, work.performance, work.searching ? 1 : 0};
  return longs(env, values, 6);
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeHardship(JNIEnv *env, jobject self,
                                                                  jlong handle, jlong person) {
  (void)self;
  life_hardship hardship;
  memset(&hardship, 0, sizeof hardship);
  if (life_person_hardship(WORLD(handle), (life_person)person, &hardship) != LIFE_OK) return NULL;
  jlong values[5 + sizeof hardship.exits];
  values[0] = hardship.hardship;
  values[1] = hardship.months_in;
  values[2] = hardship.working_exit;
  values[3] = hardship.months_until_compounding;
  values[4] = hardship.exit_count;
  for (uint8_t i = 0; i < hardship.exit_count; i++) values[5 + i] = hardship.exits[i];
  return longs(env, values, (jsize)(5 + hardship.exit_count));
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativePapers(JNIEnv *env, jobject self,
                                                                jlong handle, jlong person) {
  (void)self;
  life_papers papers;
  memset(&papers, 0, sizeof papers);
  if (life_person_papers(WORLD(handle), (life_person)person, &papers) != LIFE_OK) return NULL;
  jlong values[23] = {papers.status,
                      papers.origin,
                      papers.sponsor,
                      papers.proceedings,
                      papers.relief_used,
                      papers.after_leaving,
                      papers.may_work,
                      papers.tied_to_one_employer,
                      papers.works_without_permission,
                      papers.permanent,
                      papers.precarious,
                      papers.departed,
                      papers.arrived,
                      papers.credential_unrecognised,
                      papers.bar_years,
                      papers.hours_cap,
                      papers.months_present,
                      papers.queue_months_remaining,
                      (jlong)papers.expires_minute,
                      papers.renewal_cost_cents,
                      papers.fees_paid_cents,
                      papers.naturalisation_eligible,
                      papers.naturalisation_reason};
  return longs(env, values, 23);
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeRelief(JNIEnv *env, jobject self,
                                                                jlong handle, jlong person) {
  (void)self;
  life_relief relief;
  memset(&relief, 0, sizeof relief);
  if (life_person_relief(WORLD(handle), (life_person)person, &relief) != LIFE_OK) return NULL;
  jlong values[3 + 3 * (sizeof relief.available / sizeof relief.available[0])];
  values[0] = relief.count;
  values[1] = relief.represented;
  values[2] = relief.years_present;
  for (uint8_t i = 0; i < relief.count; i++) {
    values[3 + i * 3] = relief.available[i];
    values[4 + i * 3] = relief.cost_cents[i];
    values[5 + i * 3] = relief.odds_bps[i];
  }
  return longs(env, values, (jsize)(3 + relief.count * 3));
}

JNIEXPORT void JNICALL Java_engine_life_World_nativeDepart(JNIEnv *env, jobject self, jlong handle,
                                                          jlong person, jboolean voluntary) {
  (void)env; (void)self;
  life_person_depart(WORLD(handle), (life_person)person, voluntary ? 1 : 0);
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeLifeMap(JNIEnv *env, jobject self,
                                                                 jlong handle, jlong person,
                                                                 jint limit) {
  (void)self;
  if (limit <= 0) return longs(env, NULL, 0);
  life_route *routes = (life_route *)calloc((size_t)limit, sizeof(life_route));
  if (routes == NULL) return longs(env, NULL, 0);
  uint32_t count = life_world_life_map(WORLD(handle), (life_person)person, routes, (uint32_t)limit);
  jlong *values = (jlong *)calloc((size_t)count * 6 + 1, sizeof(jlong));
  if (values == NULL) {
    free(routes);
    return longs(env, NULL, 0);
  }
  for (uint32_t i = 0; i < count; i++) {
    values[i * 6 + 0] = routes[i].destination;
    values[i * 6 + 1] = routes[i].total_months;
    values[i * 6 + 2] = routes[i].total_money_cents;
    values[i * 6 + 3] = routes[i].forgone_income_cents;
    values[i * 6 + 4] = routes[i].risk_bps;
    values[i * 6 + 5] = routes[i].obstacle;
  }
  jlongArray out = longs(env, values, (jsize)(count * 6));
  free(values);
  free(routes);
  return out;
}

JNIEXPORT jlongArray JNICALL Java_engine_life_World_nativeTopics(JNIEnv *env, jobject self,
                                                                jlong handle, jlong speaker,
                                                                jlong listener, jint place_kind,
                                                                jint limit) {
  (void)self;
  if (limit <= 0) return longs(env, NULL, 0);
  life_topic *topics = (life_topic *)calloc((size_t)limit, sizeof(life_topic));
  if (topics == NULL) return longs(env, NULL, 0);
  uint32_t count = life_person_topics(WORLD(handle), (life_person)speaker, (life_person)listener,
                                      (uint8_t)place_kind, topics, (uint32_t)limit);
  jlong *values = (jlong *)calloc((size_t)count * 3 + 1, sizeof(jlong));
  if (values == NULL) {
    free(topics);
    return longs(env, NULL, 0);
  }
  for (uint32_t i = 0; i < count; i++) {
    values[i * 3 + 0] = topics[i].weight;
    values[i * 3 + 1] = topics[i].topic;
    values[i * 3 + 2] = topics[i].line_id;
  }
  jlongArray out = longs(env, values, (jsize)(count * 3));
  free(values);
  free(topics);
  return out;
}

JNIEXPORT jbyteArray JNICALL Java_engine_life_World_nativeSnapshot(JNIEnv *env, jobject self,
                                                                  jlong handle) {
  (void)self;
  size_t needed = 0;
  life_world_snapshot(WORLD(handle), NULL, 0, &needed);
  uint8_t *bytes = (uint8_t *)malloc(needed == 0 ? 1 : needed);
  if (bytes == NULL) return (*env)->NewByteArray(env, 0);
  size_t written = 0;
  life_world_snapshot(WORLD(handle), bytes, needed, &written);
  jbyteArray out = (*env)->NewByteArray(env, (jsize)written);
  if (out != NULL) (*env)->SetByteArrayRegion(env, out, 0, (jsize)written, (const jbyte *)bytes);
  free(bytes);
  return out;
}

JNIEXPORT jlong JNICALL Java_engine_life_World_nativeHash(JNIEnv *env, jobject self, jlong handle) {
  (void)env; (void)self;
  uint64_t value = 0;
  life_world_hash(WORLD(handle), &value);
  return (jlong)value;
}

/* Labels. Static strings the engine owns, copied into a Java string once. */
#define LABEL(name, call)                                                                     \
  JNIEXPORT jstring JNICALL Java_engine_life_World_##name(JNIEnv *env, jclass self,     \
                                                          jint id) {                        \
    (void)self;                                                                               \
    return text(env, call);                                                                   \
  }

LABEL(stageLabel, life_stage_label((uint8_t)id))
LABEL(occupationTitle, life_occupation_title((uint16_t)id))
LABEL(hardshipLabel, life_hardship_label((uint8_t)id))
LABEL(exitLabel, life_exit_label((uint8_t)id))
LABEL(lifeStateLabel, life_life_state_label((uint8_t)id))
LABEL(credentialLabel, life_credential_label((uint8_t)id))
LABEL(conditionLabel, life_condition_label((uint8_t)id))
LABEL(kinshipLabel, life_kinship_label((uint8_t)id))
LABEL(topicLabel, life_topic_label((uint8_t)id))
LABEL(statusLabel, life_status_label((uint8_t)id))
LABEL(originLabel, life_origin_label((uint8_t)id))
LABEL(sponsorLabel, life_sponsor_label((uint8_t)id))
LABEL(proceedingsLabel, life_proceedings_label((uint8_t)id))
LABEL(reliefLabel, life_relief_label((uint8_t)id))
LABEL(statusLossLabel, life_status_loss_label((uint8_t)id))
LABEL(afterLeavingLabel, life_after_leaving_label((uint8_t)id))
LABEL(givenName, life_given_name((uint16_t)id))
LABEL(familyName, life_family_name((uint16_t)id))

JNIEXPORT jstring JNICALL Java_engine_life_World_lineText(JNIEnv *env, jclass self,
                                                         jint line_id) {
  (void)self;
  char said[512];
  said[0] = 0;
  life_line_text((uint32_t)line_id, said, (uint32_t)sizeof said);
  return text(env, said);
}
