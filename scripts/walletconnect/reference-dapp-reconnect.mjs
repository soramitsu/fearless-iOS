// Live, disposable WalletConnect peer for WalletConnectLiveSigningTests.testReconnectAfterUnverifiedHistory.
// The SDK and ox live outside the repo. Use a new private FEARLESS_WC_EXCHANGE directory for each run.
// Only message signatures are requested. No transaction is created, signed or sent.
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { createRequire } from 'node:module';
import path from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { pathToFileURL } from 'node:url';

const reference = process.env.WALLETCONNECT_REFERENCE_SDK;
const projectId = process.env.WALLETCONNECT_PROJECT_ID;
const exchange = process.env.FEARLESS_WC_EXCHANGE;
const relayUrl = process.env.WALLETCONNECT_RELAY_URL ?? 'wss://relay.walletconnect.org';
if (!reference || !projectId || !exchange) {
  console.error('Set WALLETCONNECT_REFERENCE_SDK, WALLETCONNECT_PROJECT_ID and FEARLESS_WC_EXCHANGE.');
  process.exit(2);
}
const requireFrom = createRequire(path.join(path.resolve(reference), 'package.json'));
const sdk = await import(pathToFileURL(requireFrom.resolve('@walletconnect/sign-client')).href);
const SignClient = sdk.SignClient ?? sdk.default?.SignClient ?? sdk.default;
const PersonalMessage = requireFrom('ox/PersonalMessage');
const Signature = requireFrom('ox/Signature');
const Secp256k1 = requireFrom('ox/Secp256k1');
const Hex = requireFrom('ox/Hex');
const values = new Map();
const storage = {
  getKeys: async () => [...values.keys()],
  getEntries: async () => [...values].map(([key, value]) => [key, JSON.parse(value)]),
  getItem: async (key) => (values.has(key) ? JSON.parse(values.get(key)) : undefined),
  setItem: async (key, value) => void values.set(key, JSON.stringify(value, (_, v) => (typeof v === 'bigint' ? v.toString() : v))),
  removeItem: async (key) => void values.delete(key),
};
const client = await SignClient.init({
  projectId,
  relayUrl,
  metadata: { name: 'Fearless reconnect check', description: 'Disposable relay test', url: 'https://fearlesswallet.io/', icons: [] },
  storage,
  logger: 'silent',
});

const steps = [];
const step = (name, code) => {
  steps.push({ name, at: new Date().toISOString(), code });
  console.log('[dapp]', name);
};
const write = (name, text = 'ready') => fs.writeFile(path.join(exchange, name), text, { mode: 0o600, flag: 'wx' });
const waitFor = async (name) => {
  while (true) {
    try {
      await fs.access(path.join(exchange, name));
      return;
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    await delay(100);
  }
};
const bounded = async (promise, seconds = 120) => {
  let timer;
  try {
    return await Promise.race([
      promise,
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('Timeout')), seconds * 1000);
      }),
    ]);
  } finally {
    clearTimeout(timer);
  }
};
const event = (name, topic) => new Promise((resolve) => {
  const listener = (payload) => {
    if (payload.topic !== topic) return;
    client.off(name, listener);
    resolve();
  };
  client.on(name, listener);
});

const checks = {};
const retired = new Set();
const result = { ok: false, steps, checks };
try {
  for (const phase of ['missing', 'merged', 'fresh']) {
    const chains = phase === 'merged' ? ['eip155:1', 'eip155:137'] : ['eip155:1'];
    const methods = phase === 'fresh' ? ['personal_sign'] : ['personal_sign', 'eth_signTypedData_v4'];
    const { uri, approval } = await client.connect({ optionalNamespaces: { eip155: { chains, methods, events: [] } } });
    await write(`uri-${phase}.txt`, uri);
    step(`${phase} proposal published`);
    const session = await bounded(approval(), 210);
    const { topic } = session;
    assert(!retired.has(topic));
    assert.deepEqual(Object.keys(session.namespaces), ['eip155']);
    const grant = session.namespaces.eip155;
    assert.deepEqual(new Set(grant.methods), new Set(methods));
    assert.deepEqual(new Set(grant.chains), new Set(chains));
    const account = grant.accounts.find((id) => id.startsWith('eip155:1:')).split(':')[2];
    assert.deepEqual(new Set(grant.accounts), new Set(chains.map((chain) => chain + ':' + account)));
    const deleted = event('session_delete', topic);
    // Complete a relay round trip after settlement before letting the wallet stop its client.
    await bounded(client.ping({ topic }));
    await write('settled-' + phase);
    step(`${phase} session settled with exact permissions`);
    const message = Hex.fromString('Fearless disposable relay check ' + phase);
    const request = () => client.request({ topic, chainId: 'eip155:1', request: { method: 'personal_sign', params: [message, account] } });
    if (phase !== 'fresh') {
      await bounded(waitFor('stopped-' + phase));
      const sent = event('session_request_sent', topic);
      const refusal = request().then(() => null, (error) => error.code);
      await bounded(sent);
      await write('sent-' + phase);
      step(`${phase} request published while wallet stopped`);
      const code = await bounded(refusal);
      assert.equal(code, 5101);
      checks[phase + 'Refusal'] = code;
      step(`${phase} request refused`, code);
      await bounded(client.ping({ topic }));
      step(`${phase} session still answers ping`);
      await write('refused-' + phase);
    } else {
      assert.equal(retired.size, 2);
      const signature = await bounded(request());
      const signer = Secp256k1.recoverAddress({
        payload: PersonalMessage.getSignPayload(message),
        signature: Signature.fromHex(signature),
      });
      assert(signer.toLowerCase() === account.toLowerCase());
      checks.newTopic = true;
      checks.messageOnly = true;
      checks.signerVerified = true;
      step('fresh personal_sign verified');
      await write('verified');
    }
    await bounded(deleted);
    retired.add(topic);
    checks[phase + 'Disconnected'] = true;
    step(`${phase} session deleted by wallet`);
  }
  result.ok = true;
} catch {
  step('failed');
} finally {
  await write('result.json', JSON.stringify(result, null, 2));
  process.exit(result.ok ? 0 : 1);
}
