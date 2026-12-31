const fs = require('node:fs')
const path = require('node:path')
const crypto = require('node:crypto')
const assert = require('node:assert/strict')
// Run with @tonconnect/sdk and @ton/core installed. TON_SDK_MODULES can point to an existing node_modules.
const load = name => require(process.env.TON_SDK_MODULES ? path.join(process.env.TON_SDK_MODULES, name) : name)
const { TonConnect } = load('@tonconnect/sdk')
const { Cell, Address } = load('@ton/core')
const exchange = process.argv[2]
if (!exchange) throw new Error('Pass the path for the disposable SDK link file.')
const values = new Map()
const manifestUrl = 'https://ton-connect.github.io/demo-dapp-with-react-ui/tonconnect-manifest.json'
const connector = new TonConnect({
  manifestUrl,
  storage: {
    getItem: async key => values.get(key) ?? null,
    setItem: async (key, value) => { values.set(key, value) },
    removeItem: async key => { values.delete(key) }
  },
  analytics: { mode: 'off' },
  disableAutoPauseConnection: true
})
const challenge = 'SDK proof + ' + crypto.randomBytes(16).toString('hex')
let connected = false
const timeout = setTimeout(() => { console.error('SDK peer timed out'); process.exit(1) }, 360_000)
connector.onStatusChange(wallet => {
  if (wallet) {
    const account = wallet.account
    assert.equal(account.chain, '-239')
    assert.equal(wallet.device.platform, 'mac')
    const address = Address.parseRaw(account.address)
    assert.equal(Cell.fromBase64(account.walletStateInit).hash().toString('hex'), address.hash.toString('hex'))
    const proof = wallet.connectItems.tonProof.proof
    assert.equal(proof.domain.value, 'ton-connect.github.io')
    assert.equal(proof.domain.lengthBytes, Buffer.byteLength(proof.domain.value))
    assert.equal(proof.payload, challenge)
    const wc = Buffer.alloc(4); wc.writeInt32BE(address.workChain)
    const len = Buffer.alloc(4); len.writeUInt32LE(proof.domain.lengthBytes)
    const ts = Buffer.alloc(8); ts.writeBigUInt64LE(BigInt(proof.timestamp))
    const hash = bytes => crypto.createHash('sha256').update(bytes).digest()
    const inner = hash(Buffer.concat([Buffer.from('ton-proof-item-v2/'), wc, address.hash, len, Buffer.from(proof.domain.value), ts, Buffer.from(challenge)]))
    const digest = hash(Buffer.concat([Buffer.from([255, 255]), Buffer.from('ton-connect'), inner]))
    const spki = Buffer.from('302a300506032b6570032100' + account.publicKey, 'hex')
    const key = crypto.createPublicKey({key: spki, format: 'der', type: 'spki'})
    assert(crypto.verify(null, digest, key, Buffer.from(proof.signature, 'base64')))
    console.log('SDK verified mainnet V4R2 StateInit, site, original nonce and Ed25519 sign-in proof.')
    connected = true
  } else if (connected) {
    console.log('SDK received disconnect after native app restart.')
    clearTimeout(timeout)
    process.exit(0)
  }
}, e => { console.error(e); process.exit(1) })
const link = connector.connect({ universalLink: 'fearless-tc://', bridgeUrl: 'https://bridge.tonapi.io/bridge' }, {request: {tonProof: challenge}})
fs.writeFileSync(exchange, link, {mode: 0o600})
