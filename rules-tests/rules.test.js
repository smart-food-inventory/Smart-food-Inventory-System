// Tests for database.rules.json, run against the Realtime Database emulator.
// Start it with `npm test` (firebase emulators:exec sets the host/port env vars).
const { test, before, after, beforeEach } = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} = require('@firebase/rules-unit-testing');

const OWNER = 'owner-uid'; // creator, householdId == their uid
const MEMBER = 'member-uid'; // joined with an invite
const STRANGER = 'stranger-uid'; // not in the household
const OTHER_OWNER = 'other-owner-uid'; // a different household
const FRIDGE = 'fridge-device-uid'; // fridge screen linked to OWNER
const OTHER_FRIDGE = 'other-fridge-uid'; // fridge screen linked to OTHER_OWNER

let env;

function parseHostPort() {
  // emulators:exec sets this, e.g. "127.0.0.1:9000"
  const hp = process.env.FIREBASE_DATABASE_EMULATOR_HOST || '127.0.0.1:9000';
  const [host, port] = hp.split(':');
  return { host, port: Number(port) };
}

before(async () => {
  const { host, port } = parseHostPort();
  env = await initializeTestEnvironment({
    projectId: 'demo-freshtrack',
    database: {
      host,
      port,
      rules: fs.readFileSync(
        path.join(__dirname, '..', 'database.rules.json'),
        'utf8',
      ),
    },
  });
});

after(async () => {
  if (env) await env.cleanup();
});

beforeEach(async () => {
  await env.clearDatabase();
  // Seed with rules turned off.
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.database();
    await db.ref('users/' + OWNER).set({
      profile: { name: 'Owner' },
      fridge_items: {
        milk: {
          name: 'Milk',
          fullness: '🌕 Full',
          expiration: '2026-12-01',
          type: 'barcode',
          barcode: '123',
        },
      },
      members: { [MEMBER]: { code: 'ABC234', name: 'Member', joinedAt: 1 } },
    });
    await db.ref('users/' + OTHER_OWNER).set({
      fridge_items: { eggs: { name: 'Eggs' } },
    });
    await db.ref('devices/' + FRIDGE).set({ owner: OWNER });
    await db.ref('devices/' + OTHER_FRIDGE).set({ owner: OTHER_OWNER });
    await db.ref('invites/ABC234').set({
      household: OWNER,
      expires: Date.now() + 60 * 60 * 1000,
    });
    // Legacy top-level data.
    await db.ref('fridge_items/old1').set({ name: 'Old item' });
    await db.ref('status').set({ door: 'closed' });
    await db.ref('alerts').set({ a1: 'warm' });
    await db.ref('events').set({ e1: 'opened' });
  });
});

const as = (uid) => env.authenticatedContext(uid).database();
const anon = () => env.unauthenticatedContext().database();
const item = { name: 'Cheese', fullness: '🌓 1/2', expiration: '', type: 'barcode', barcode: '' };

// --- household members ---

test('owner can read and write their household items', async () => {
  const db = as(OWNER);
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/milk').get());
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/cheese').set(item));
  await assertSucceeds(db.ref('users/' + OWNER + '/shopping_cart/c1').set({ name: 'Bread' }));
});

test('member can read and write the household items', async () => {
  const db = as(MEMBER);
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/milk').get());
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/cheese').set(item));
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/milk').remove());
});

// --- non-members ---

test('non-member cannot read or write the household items', async () => {
  const db = as(STRANGER);
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/milk').get());
  await assertFails(db.ref('users/' + OWNER + '/fridge_items').get());
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/cheese').set(item));
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/milk').remove());
});

test('member of one household cannot touch another household', async () => {
  const db = as(MEMBER);
  await assertFails(db.ref('users/' + OTHER_OWNER + '/fridge_items/eggs').get());
  await assertFails(db.ref('users/' + OTHER_OWNER + '/fridge_items/x').set(item));
});

test('user can write only their own space', async () => {
  const db = as(STRANGER);
  await assertSucceeds(db.ref('users/' + STRANGER + '/fridge_items/a').set(item));
  await assertSucceeds(db.ref('users/' + STRANGER + '/fridge_items/a').get());
});

test('a user cannot add themselves as a member without a valid invite', async () => {
  const db = as(STRANGER);
  const path = 'users/' + OWNER + '/members/' + STRANGER;
  await assertFails(db.ref(path).set({ code: 'NOPE22', name: 'x', joinedAt: 1 }));
  await assertSucceeds(db.ref(path).set({ code: 'ABC234', name: 'x', joinedAt: 1 }));
});

test('an expired invite cannot be used to join', async () => {
  await env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.database().ref('invites/OLD234').set({ household: OWNER, expires: 1 });
  });
  await assertFails(
    as(STRANGER)
      .ref('users/' + OWNER + '/members/' + STRANGER)
      .set({ code: 'OLD234', name: 'x', joinedAt: 1 }),
  );
});

// --- fridge devices ---

test('linked fridge device can read and write its owner household', async () => {
  const db = as(FRIDGE);
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/milk').get());
  await assertSucceeds(db.ref('users/' + OWNER + '/fridge_items/cheese').set(item));
});

test('linked fridge device cannot read or write another household', async () => {
  const db = as(FRIDGE);
  await assertFails(db.ref('users/' + OTHER_OWNER + '/fridge_items/eggs').get());
  await assertFails(db.ref('users/' + OTHER_OWNER + '/fridge_items/x').set(item));
});

test('an unlinked device id gets no household access', async () => {
  const db = as('never-linked-device');
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/milk').get());
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/x').set(item));
});

test('fridge device cannot re-point itself at another household', async () => {
  const db = as(FRIDGE);
  await assertFails(db.ref('devices/' + FRIDGE + '/owner').set(OTHER_OWNER));
});

test('household members can link a new fridge, strangers cannot', async () => {
  await assertSucceeds(as(MEMBER).ref('devices/new-fridge/owner').set(OWNER));
  await assertFails(as(STRANGER).ref('devices/new-fridge2/owner').set(OWNER));
});

// --- unauthenticated ---

test('unauthenticated users get nothing', async () => {
  const db = anon();
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/milk').get());
  await assertFails(db.ref('users/' + OWNER + '/fridge_items/x').set(item));
  await assertFails(db.ref('memberships/' + OWNER).get());
  await assertFails(db.ref('invites/ABC234').get());
  await assertFails(db.ref('devices/' + FRIDGE).get());
  await assertFails(db.ref('bme/latest').get());
  await assertFails(db.ref('fridge_items').get());
  await assertFails(db.ref('fridge_items/x').set({ name: 'x' }));
  await assertFails(db.ref('status').get());
});

// --- memberships / invites ---

test('memberships are private to their owner', async () => {
  await assertSucceeds(as(OWNER).ref('memberships/' + OWNER).set(OWNER));
  await assertSucceeds(as(OWNER).ref('memberships/' + OWNER).get());
  await assertFails(as(STRANGER).ref('memberships/' + OWNER).get());
});

// --- bme ---

test('only the sensor account writes bme history; any signed-in user reads', async () => {
  const SENSOR = 'R5rh0ClqP5U3t3gU43NCZgVDCVr1';
  const rec = { ts: 1700000000, t: 4, h: 50 };
  await assertSucceeds(as(SENSOR).ref('bme/history/1700000000').set(rec));
  await assertFails(as(STRANGER).ref('bme/history/1700000001').set({ ...rec, ts: 1700000001 }));
  await assertSucceeds(as(STRANGER).ref('bme/history/1700000000').get());
});

// --- legacy top-level paths: CURRENT behaviour ---
// NOTE: another PR is tightening /fridge_items. These tests document the rules
// as they are on this branch (any signed-in user can read AND write the legacy
// top-level /fridge_items). When that PR lands, update the two tests marked
// LEGACY-FRIDGE-ITEMS so they expect assertFails for non-owners.

test('LEGACY-FRIDGE-ITEMS: any signed-in user can read top-level fridge_items (current rules)', async () => {
  await assertSucceeds(as(STRANGER).ref('fridge_items').get());
});

test('LEGACY-FRIDGE-ITEMS: any signed-in user can write top-level fridge_items (current rules)', async () => {
  await assertSucceeds(as(STRANGER).ref('fridge_items/new1').set({ name: 'Anything' }));
  await assertSucceeds(as(STRANGER).ref('fridge_items/old1').remove());
});

test('legacy status, alerts, events: signed-in read, nobody writes', async () => {
  for (const p of ['status', 'alerts', 'events']) {
    await assertSucceeds(as(STRANGER).ref(p).get());
    await assertFails(as(STRANGER).ref(p + '/x').set('y'));
  }
});
