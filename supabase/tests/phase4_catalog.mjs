import assert from 'node:assert/strict';
import { denied, localAuthFixture, one, success, uuid } from './local_auth_fixture.mjs';

let fixture;
let passed = 0;

function pass(label) {
  passed += 1;
  console.log(`PASS ${passed}: ${label}`);
}

const rawId = (account) => account.id.slice(1, -1);
const equalFilter = (key, value) => `&${key}=eq.${encodeURIComponent(value)}`;

try {
  fixture = localAuthFixture(process.env.SMART_DEADLINE_TEST_STACK ?? 'phase4-verification');
  const { createUser, elevate, rpc, rows, signIn, sql } = fixture;
  const regular = await createUser('phase4-regular');
  const other = await createUser('phase4-other');
  const operator = await createUser('phase4-operator', { role: 'admin' });
  for (const [account, language] of [[regular, 'ar'], [other, 'fr'], [operator, 'en']]) {
    success(await rpc(account.token, 'complete_onboarding', { p_language: language }), 'Onboard catalog fixture');
  }
  sql(`update app_private.user_roles set role = 'admin' where user_id = ${operator.id};`);
  const admin = (await elevate(operator.token, 'Phase 4')).access_token;

  const adminCall = (operation, body) => rpc(admin, operation, body);
  const snapshot = async (token) => success(await rpc(token, 'catalog_snapshot', {}), 'Read catalog snapshot');
  const assign = (template, users, { all = false, active = true, preview = false } = {}) =>
    adminCall('set_category_assignments', {
      p_template_id: template, p_user_ids: users, p_all: all, p_active: active, p_preview: preview,
    });

  const seedNames = ['Vehicle', 'Home', 'University', 'Personal documents'];
  const templateNames = success(await rows(admin, 'template_translations'), 'Read seed names');
  const seeded = templateNames.filter((row) => row.locale === 'en' && seedNames.includes(row.name));
  assert.deepEqual(seeded.map((row) => row.name).sort(), seedNames.sort());
  const typeNames = success(await rows(admin, 'type_translations'), 'Read seed type names');
  for (const template of seeded) {
    assert.deepEqual(
      templateNames.filter((row) => row.template_id === template.template_id).map((row) => row.locale).sort(),
      ['ar', 'en', 'fr'],
    );
    const types = success(await rows(admin, 'deadline_types', equalFilter('template_id', template.template_id)),
      'Read seeded types');
    assert.ok(types.length >= 4 && types.every((type) => type.status === 'published'));
    for (const type of types) {
      assert.deepEqual(typeNames.filter((row) => row.type_id === type.id).map((row) => row.locale).sort(),
        ['ar', 'en', 'fr']);
    }
    for (const view of ['category_assignments', 'category_instances', 'deadlines']) {
      const records = await rows(admin, view, equalFilter('template_id', template.template_id));
      assert.deepEqual(success(records, 'Check seed defines structure only'), []);
    }
  }
  const licence = typeNames.filter((row) => row.locale === 'en' && row.name === 'Driving licence');
  assert.equal(licence.length, 1);
  const personal = seeded.find((row) => row.name === 'Personal documents').template_id;
  assert.equal(one(await rows(admin, 'deadline_types', equalFilter('id', licence[0].type_id)),
    'Read the personal driving licence').template_id, personal);
  pass('editable three-language seed definitions contain a single personal licence and no assignments or deadlines');

  const vehicle = seeded.find((row) => row.name === 'Vehicle').template_id;
  denied(await rpc(undefined, 'catalog_snapshot', {}));
  assert.deepEqual(await snapshot(operator.token), [], 'AAL1 administrator is ineligible');
  assert.deepEqual(await snapshot(admin), [], 'Admin uses the separate protected management reads');
  assert.deepEqual(await snapshot(regular.token), []);
  denied(await rpc(regular.token, 'set_category_assignments', {
    p_template_id: vehicle, p_user_ids: [rawId(regular)], p_all: false, p_active: true, p_preview: true,
  }), '42501');
  pass('anonymous sessions and low-assurance administrators see no catalog and regular users cannot assign it');

  const assignmentPreview = success(await assign(vehicle, [rawId(regular)], { preview: true }),
    'Preview a selected assignment');
  assert.deepEqual(assignmentPreview.owner_ids, [rawId(regular)]);
  assert.deepEqual(await snapshot(regular.token), []);
  success(await assign(vehicle, [rawId(regular)]), 'Assign only the selected account');
  assert.deepEqual(await snapshot(other.token), []);
  const [inherited] = await snapshot(regular.token);
  assert.deepEqual(inherited.names, { en: 'Vehicle', fr: 'Véhicule', ar: 'المركبة' });
  const assignment = one(await rows(regular.token, 'category_assignments', equalFilter('template_id', vehicle)),
    'Read selected assignment');
  const secondInstance = {
    p_instance_id: null, p_assignment_id: assignment.id, p_active: true, p_sort_order: -1,
    p_custom_name: true, p_name_en: 'Car 2', p_name_fr: 'Voiture 2', p_name_ar: 'السيارة 2',
  };
  denied(await adminCall('save_category_instance', { ...secondInstance, p_name_ar: '  ' }), '22023');
  assert.equal((await snapshot(regular.token)).length, 1, 'Rejected instance edit must roll back');
  const customId = success(await adminCall('save_category_instance', secondInstance), 'Create a second car');
  const [custom, original] = await snapshot(regular.token);
  assert.equal(custom.id, customId);
  assert.equal(original.id, inherited.id);
  assert.deepEqual(custom.names, { en: 'Car 2', fr: 'Voiture 2', ar: 'السيارة 2' });
  assert.deepEqual(custom.types.map((type) => type.id), original.types.map((type) => type.id));
  assert.deepEqual(new Set(Object.keys(custom)), new Set(['id', 'icon', 'names', 'types']));
  const firstSlot = custom.types[0];
  assert.deepEqual(new Set(Object.keys(firstSlot)), new Set(['id', 'deadline_id', 'icon', 'names']));
  assert.notEqual(firstSlot.deadline_id, original.types[0].deadline_id);
  success(await rpc(regular.token, 'set_deadline_end_date', {
    p_deadline_id: firstSlot.deadline_id, p_expected_revision: 0, p_end_date: '2096-01-02',
  }), 'Configure only the second car slot');
  const otherSlot = one(await rows(regular.token, 'deadlines',
    equalFilter('id', original.types[0].deadline_id)), 'Read corresponding independent slot');
  assert.equal(otherSlot.date_revision, 0);
  assert.equal(otherSlot.end_date, null);
  pass('selected assignments are scoped and same-template instances retain independent ordered deadline slots');

  const typeFields = {
    p_type_id: null, p_template_id: vehicle, p_status: 'published', p_icon: 'documents', p_sort_order: -1,
    p_name_en: '  Catalog test  ', p_name_fr: 'Catalogue test', p_name_ar: 'اختبار الفهرس',
  };
  denied(await adminCall('save_deadline_type', { ...typeFields, p_name_fr: '' }), '22023');
  for (const instance of await snapshot(regular.token)) {
    assert.equal(instance.types.some((type) => type.names.en === 'Catalog test'), false);
  }
  const draft = success(await adminCall('save_deadline_type', { ...typeFields, p_status: 'draft' }), 'Save draft type');
  const hasType = async (typeId) =>
    (await snapshot(regular.token)).some((instance) => instance.types.some((type) => type.id === typeId));
  assert.equal(await hasType(draft), false);
  success(await adminCall('save_deadline_type', { ...typeFields, p_type_id: draft }), 'Publish draft translations');
  const published = (await snapshot(regular.token))[0].types[0];
  assert.equal(published.id, draft);
  assert.deepEqual(published.names, { en: 'Catalog test', fr: 'Catalogue test', ar: 'اختبار الفهرس' });
  success(await adminCall('save_deadline_type', { ...typeFields, p_type_id: draft, p_status: 'archived' }),
    'Archive published type');
  assert.equal(await hasType(draft), false);
  success(await adminCall('save_deadline_type', { ...typeFields, p_type_id: draft, p_name_en: 'Renamed entry' }),
    'Restore and rename the type');
  const restored = (await snapshot(regular.token))[0].types[0];
  assert.equal(restored.deadline_id, published.deadline_id);
  assert.equal(restored.names.en, 'Renamed entry');
  pass('three names publish atomically and draft, archive, restore and rename preserve deadline identity');

  assert.throws(() => {
    sql(`delete from app_private.instance_translations where instance_id = ${uuid(customId)} and locale = 'ar';`);
  }, /fixture setup/);
  assert.deepEqual((await snapshot(regular.token))[0].names, {
    en: 'Car 2', fr: 'Voiture 2', ar: 'السيارة 2',
  });

  success(await assign(vehicle, [rawId(regular)], { active: false }), 'Revoke the selected assignment');
  assert.deepEqual(await snapshot(regular.token), []);
  assert.deepEqual(await snapshot(other.token), []);
  success(await assign(vehicle, [rawId(regular)]), 'Restore the selected assignment');
  const restoredSlot = one(await rows(regular.token, 'deadlines', equalFilter('id', firstSlot.deadline_id)),
    'Read pre-revocation configured slot');
  assert.equal(restoredSlot.end_date, '2096-01-02');
  assert.equal(restoredSlot.date_revision, 1);
  pass('incomplete custom names cannot commit and assignment revocation preserves dates');

  const emptyTemplate = {
    p_template_id: null, p_status: 'published', p_icon: 'other', p_sort_order: -2,
    p_name_en: 'Empty fixture', p_name_fr: 'Catégorie vide', p_name_ar: 'فئة فارغة',
  };
  const emptyId = success(await adminCall('save_category_template', emptyTemplate), 'Publish an empty template');
  const allPreview = success(await assign(emptyId, [], { all: true, preview: true }), 'Preview all active accounts');
  assert.ok(allPreview.owner_ids.includes(rawId(regular)) && allPreview.owner_ids.includes(rawId(other)));
  assert.deepEqual(await snapshot(other.token), []);
  success(await assign(emptyId, [], { all: true }), 'Assign the template to active accounts');
  const [empty] = await snapshot(other.token);
  assert.deepEqual(empty.names, { en: 'Empty fixture', fr: 'Catégorie vide', ar: 'فئة فارغة' });
  assert.deepEqual(empty.types, []);
  success(await adminCall('save_category_template', {
    ...emptyTemplate, p_template_id: emptyId, p_status: 'archived',
  }), 'Archive empty template');
  assert.deepEqual(await snapshot(other.token), []);
  pass('an all-accounts assignment materializes existing accounts and includes an eligible empty category');

  sql(`update app_private.profiles set status = 'deactivated' where user_id = ${regular.id};`);
  const duringDeactivation = success(await adminCall('save_deadline_type', {
    ...typeFields, p_name_en: 'Published while inactive',
  }), 'Publish a type while an assigned account is deactivated');
  assert.deepEqual(await snapshot(regular.token), []);
  sql(`update app_private.profiles set status = 'active' where user_id = ${regular.id};`);
  const resumed = await signIn(regular.email, regular.password);
  const afterReturn = await snapshot(resumed.access_token);
  const newSlots = afterReturn.flatMap((instance) => instance.types.filter((type) => type.id === duringDeactivation));
  assert.equal(newSlots.length, 2);
  assert.notEqual(newSlots[0].deadline_id, newSlots[1].deadline_id);
  assert.deepEqual(await snapshot(other.token), []);
  pass('deactivated owners receive new slots only for existing assignments and can read them after reactivation');

  console.log(`Phase 4 catalog verification passed (${passed} groups).`);
} catch (error) {
  console.error(`Phase 4 verification failed after ${passed} groups: ${error.message}`);
  const location = error.stack?.split('\n').find((line) => /phase4_catalog\.mjs:\d+:\d+/.test(line));
  if (location) console.error(location.trim());
  process.exitCode = 1;
} finally {
  fixture?.dispose();
}
