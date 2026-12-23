import CryptoKit
import Foundation

/// The encapsulation half of ML-KEM-768 (FIPS 203), the key agreement of Iroha Connect on data model 5. Shared with the
/// Mac app through a symbolic link. CryptoKit has it from iOS 26 and macOS 26; earlier systems use the code below. The
/// wallet only encapsulates to an app's key, so there is no key generation and no decapsulation here.
enum IrohaMLKEM768 {
    static let publicKeyBytes = 1184
    static let ciphertextBytes = 1088
    static let entropyBytes = 32

    struct Encapsulation {
        let ciphertext: Data
        let sharedSecret: SymmetricKey
    }

    enum Failure: Error, Equatable { case invalidPublicKey, invalidEntropy }

    private static let rank = 3
    private static let polynomialBytes = 384

    /// FIPS 203, 7.2: the right length and every coefficient below the modulus.
    static func isValidPublicKey(_ publicKey: Data) -> Bool {
        guard publicKey.count == publicKeyBytes else { return false }
        let bytes = [UInt8](publicKey)
        return (0 ..< rank).allSatisfy { index in
            decode12(bytes, at: index * polynomialBytes).allSatisfy { $0 < IrohaMLKEMField.modulus }
        }
    }

    static func encapsulate(to publicKey: Data) throws -> Encapsulation {
        guard isValidPublicKey(publicKey) else { throw Failure.invalidPublicKey }
        if #available(iOS 26, macOS 26, *) {
            let result = try MLKEM768.PublicKey(rawRepresentation: publicKey).encapsulate()
            return Encapsulation(ciphertext: result.encapsulated, sharedSecret: result.sharedSecret)
        }
        var entropy = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        defer { entropy.resetBytes(in: entropy.startIndex ..< entropy.endIndex) }
        return try encapsulate(to: publicKey, entropy: entropy)
    }

    /// FIPS 203, algorithm 17. `entropy` is fixed only by tests that replay published vectors.
    static func encapsulate(to publicKey: Data, entropy: Data) throws -> Encapsulation {
        guard isValidPublicKey(publicKey) else { throw Failure.invalidPublicKey }
        guard entropy.count == entropyBytes else { throw Failure.invalidEntropy }
        let key = [UInt8](publicKey)
        var message = [UInt8](entropy)
        var input = message + IrohaKeccak.sha3(key, bytes: 32)
        var digest = IrohaKeccak.sha3(input, bytes: 64)
        var randomness = Array(digest[32...])
        defer {
            eraseSecret(&message)
            eraseSecret(&input)
            eraseSecret(&digest)
            eraseSecret(&randomness)
        }
        let ciphertext = encrypt(message, to: key, randomness: randomness)
        return Encapsulation(ciphertext: Data(ciphertext), sharedSecret: SymmetricKey(data: digest[..<32]))
    }

    /// FIPS 203, algorithm 14.
    private static func encrypt(_ message: [UInt8], to key: [UInt8], randomness: [UInt8]) -> [UInt8] {
        typealias Field = IrohaMLKEMField
        let publicVector = (0 ..< rank).map { decode12(key, at: $0 * polynomialBytes) }
        let seed = Array(key[(rank * polynomialBytes)...])
        var noise = (0 ... 2 * rank).map { index -> [UInt32] in
            var input = randomness + [UInt8(index)]
            var bytes = IrohaKeccak.shake256(input, bytes: 128)
            defer {
                eraseSecret(&input)
                eraseSecret(&bytes)
            }
            return sampleNoise(bytes)
        }
        var secret = noise[..<rank].map(Field.transform)
        defer {
            for index in noise.indices { eraseSecret(&noise[index]) }
            for index in secret.indices { eraseSecret(&secret[index]) }
        }

        var ciphertext = [UInt8]()
        ciphertext.reserveCapacity(ciphertextBytes)
        for column in 0 ..< rank {
            // Row `row`, column `column` of the transposed matrix is `matrix[row][column]`, sampled from `column, row`.
            var part = [UInt32](repeating: 0, count: 256)
            defer { eraseSecret(&part) }
            for row in 0 ..< rank {
                Field.addProduct(sampleUniform(seed + [UInt8(column), UInt8(row)]), secret[row], to: &part)
            }
            Field.invert(&part)
            Field.add(noise[rank + column], to: &part)
            ciphertext += encode(part.map(compress10), bits: 10)
        }

        var part = [UInt32](repeating: 0, count: 256)
        defer { eraseSecret(&part) }
        for row in 0 ..< rank { Field.addProduct(publicVector[row], secret[row], to: &part) }
        Field.invert(&part)
        Field.add(noise[2 * rank], to: &part)
        for index in 0 ..< 256 {
            // All ones for a set bit, without a branch on the message.
            let mask = 0 &- UInt32((message[index / 8] >> UInt8(index % 8)) & 1)
            part[index] = Field.reduceOnce(part[index] + (mask & ((Field.modulus + 1) / 2)))
        }
        return ciphertext + encode(part.map(compress4), bits: 4)
    }

    /// Algorithm 7. The input is public.
    private static func sampleUniform(_ seed: [UInt8]) -> [UInt32] {
        var stream = IrohaKeccak(rate: 168, suffix: 0x1F, message: seed)
        var output = [UInt32]()
        output.reserveCapacity(256)
        while output.count < 256 {
            let bytes = stream.squeeze(168)
            for index in stride(from: 0, to: 168, by: 3) {
                let first = UInt32(bytes[index]) | (UInt32(bytes[index + 1] & 0x0F) << 8)
                let second = UInt32(bytes[index + 1] >> 4) | (UInt32(bytes[index + 2]) << 4)
                if first < IrohaMLKEMField.modulus, output.count < 256 { output.append(first) }
                if second < IrohaMLKEMField.modulus, output.count < 256 { output.append(second) }
            }
        }
        return output
    }

    /// Algorithm 8 with a width of two: each coefficient is a difference of two sums of two bits.
    private static func sampleNoise(_ bytes: [UInt8]) -> [UInt32] {
        (0 ..< 256).map { index in
            let bits = UInt32(bytes[index / 2] >> UInt8(4 * (index % 2)))
            let plus = (bits & 1) + ((bits >> 1) & 1)
            let minus = ((bits >> 2) & 1) + ((bits >> 3) & 1)
            return IrohaMLKEMField.reduceOnce(plus + IrohaMLKEMField.modulus - minus)
        }
    }

    // Rounded division by the modulus as a multiplication: a division instruction can take a time that depends on the
    // secret coefficient. The constants give the exact result for every value below the modulus.
    private static func compress10(_ value: UInt32) -> UInt32 {
        UInt32(truncatingIfNeeded: (((UInt64(value) << 10) + 1665) * 1_290_167) >> 32) & 0x3FF
    }

    private static func compress4(_ value: UInt32) -> UInt32 {
        UInt32(truncatingIfNeeded: (((UInt64(value) << 4) + 1665) * 80635) >> 28) & 0x0F
    }

    private static func decode12(_ bytes: [UInt8], at offset: Int) -> [UInt32] {
        (0 ..< 256).map { index in
            let start = offset + index / 2 * 3
            return index % 2 == 0
                ? UInt32(bytes[start]) | (UInt32(bytes[start + 1] & 0x0F) << 8)
                : UInt32(bytes[start + 1] >> 4) | (UInt32(bytes[start + 2]) << 4)
        }
    }

    private static func encode(_ values: [UInt32], bits: Int) -> [UInt8] {
        var output = [UInt8]()
        output.reserveCapacity(values.count * bits / 8)
        var buffer: UInt32 = 0
        var filled = 0
        for value in values {
            buffer |= value << UInt32(filled)
            filled += bits
            while filled >= 8 {
                output.append(UInt8(truncatingIfNeeded: buffer))
                buffer >>= 8
                filled -= 8
            }
        }
        return output
    }
}

/// Overwrites a secret before its memory is freed. The compiler may not leave `memset_s` out.
private func eraseSecret<Element: FixedWidthInteger>(_ values: inout [Element]) {
    values.withUnsafeMutableBytes { bytes in
        guard let start = bytes.baseAddress else { return }
        _ = memset_s(start, bytes.count, 0, bytes.count)
    }
}

/// Arithmetic of polynomials with 256 coefficients modulo 3329. Coefficients are always fully reduced. Results go into
/// the caller's array, so that no copy of a secret stays behind.
private enum IrohaMLKEMField {
    static let modulus: UInt32 = 3329

    /// Powers of 17 in bit-reversed order (FIPS 203, appendix A).
    private static let roots = (0 ..< 128).map { power(17, of: reversed($0)) }
    private static let squaredRoots = (0 ..< 128).map { power(17, of: 2 * reversed($0) + 1) }

    private static func reversed(_ value: Int) -> Int {
        (0 ..< 7).reduce(0) { $0 | (((value >> $1) & 1) << (6 - $1)) }
    }

    private static func power(_ base: UInt32, of exponent: Int) -> UInt32 {
        (0 ..< exponent).reduce(1) { result, _ in multiply(result, base) }
    }

    /// For a value below twice the modulus, without a branch.
    static func reduceOnce(_ value: UInt32) -> UInt32 {
        let difference = value &- modulus
        return difference &+ (modulus & (0 &- (difference >> 31)))
    }

    /// Barrett reduction of a product of two reduced coefficients.
    private static func multiply(_ left: UInt32, _ right: UInt32) -> UInt32 {
        let product = left * right
        let quotient = UInt32(truncatingIfNeeded: (UInt64(product) * 5039) >> 24)
        return reduceOnce(product - quotient * modulus)
    }

    static func add(_ other: [UInt32], to values: inout [UInt32]) {
        for index in 0 ..< 256 { values[index] = reduceOnce(values[index] + other[index]) }
    }

    /// The number-theoretic transform, algorithm 9.
    static func transform(_ polynomial: [UInt32]) -> [UInt32] {
        var values = polynomial
        var next = 1
        var length = 128
        while length >= 2 {
            for start in stride(from: 0, to: 256, by: 2 * length) {
                let root = roots[next]
                next += 1
                for index in start ..< start + length {
                    let product = multiply(root, values[index + length])
                    values[index + length] = reduceOnce(values[index] + modulus - product)
                    values[index] = reduceOnce(values[index] + product)
                }
            }
            length /= 2
        }
        return values
    }

    /// Algorithm 10.
    static func invert(_ values: inout [UInt32]) {
        var next = 127
        var length = 2
        while length <= 128 {
            for start in stride(from: 0, to: 256, by: 2 * length) {
                let root = roots[next]
                next -= 1
                for index in start ..< start + length {
                    let first = values[index]
                    values[index] = reduceOnce(first + values[index + length])
                    values[index + length] = multiply(root, reduceOnce(values[index + length] + modulus - first))
                }
            }
            length *= 2
        }
        for index in 0 ..< 256 { values[index] = multiply(values[index], 3303) }
    }

    /// Algorithm 11: adds a product of two transformed polynomials.
    static func addProduct(_ left: [UInt32], _ right: [UInt32], to values: inout [UInt32]) {
        for index in 0 ..< 128 {
            let a0 = left[2 * index], a1 = left[2 * index + 1]
            let b0 = right[2 * index], b1 = right[2 * index + 1]
            let even = reduceOnce(multiply(a0, b0) + multiply(multiply(a1, b1), squaredRoots[index]))
            let odd = reduceOnce(multiply(a0, b1) + multiply(a1, b0))
            values[2 * index] = reduceOnce(values[2 * index] + even)
            values[2 * index + 1] = reduceOnce(values[2 * index + 1] + odd)
        }
    }
}

/// SHA-3 and SHAKE (FIPS 202) over the Keccak permutation with 1600 bits of state.
struct IrohaKeccak {
    private var state = [UInt64](repeating: 0, count: 25)
    private let rate: Int
    private var position: Int

    static func sha3(_ message: [UInt8], bytes: Int) -> [UInt8] {
        var sponge = IrohaKeccak(rate: 200 - 2 * bytes, suffix: 0x06, message: message)
        defer { eraseSecret(&sponge.state) }
        return sponge.squeeze(bytes)
    }

    static func shake256(_ message: [UInt8], bytes: Int) -> [UInt8] {
        var sponge = IrohaKeccak(rate: 136, suffix: 0x1F, message: message)
        defer { eraseSecret(&sponge.state) }
        return sponge.squeeze(bytes)
    }

    init(rate: Int, suffix: UInt8, message: [UInt8]) {
        self.rate = rate
        position = 0
        for byte in message {
            combine(byte)
            position += 1
            if position == rate {
                permute()
                position = 0
            }
        }
        combine(suffix)
        position = rate - 1
        combine(0x80)
        permute()
        position = 0
    }

    private mutating func combine(_ byte: UInt8) {
        state[position / 8] ^= UInt64(byte) << UInt64(8 * (position % 8))
    }

    mutating func squeeze(_ count: Int) -> [UInt8] {
        var output = [UInt8]()
        output.reserveCapacity(count)
        while output.count < count {
            if position == rate {
                permute()
                position = 0
            }
            output.append(UInt8(truncatingIfNeeded: state[position / 8] >> UInt64(8 * (position % 8))))
            position += 1
        }
        return output
    }

    private static let roundConstants: [UInt64] = [
        0x0000_0000_0000_0001, 0x0000_0000_0000_8082, 0x8000_0000_0000_808A, 0x8000_0000_8000_8000,
        0x0000_0000_0000_808B, 0x0000_0000_8000_0001, 0x8000_0000_8000_8081, 0x8000_0000_0000_8009,
        0x0000_0000_0000_008A, 0x0000_0000_0000_0088, 0x0000_0000_8000_8009, 0x0000_0000_8000_000A,
        0x0000_0000_8000_808B, 0x8000_0000_0000_008B, 0x8000_0000_0000_8089, 0x8000_0000_0000_8003,
        0x8000_0000_0000_8002, 0x8000_0000_0000_0080, 0x0000_0000_0000_800A, 0x8000_0000_8000_000A,
        0x8000_0000_8000_8081, 0x8000_0000_0000_8080, 0x0000_0000_8000_0001, 0x8000_0000_8000_8008
    ]
    private static let rotations: [UInt64] = [
        1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14, 27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44
    ]
    private static let lanes = [10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4, 15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1]

    private mutating func permute() {
        func rotate(_ value: UInt64, _ bits: UInt64) -> UInt64 { (value << bits) | (value >> (64 - bits)) }
        for constant in Self.roundConstants {
            /// Local values and not arrays: they hold parts of a state that may be secret.
            func column(_ index: Int) -> UInt64 {
                state[index] ^ state[index + 5] ^ state[index + 10] ^ state[index + 15] ^ state[index + 20]
            }
            let (sum0, sum1, sum2, sum3, sum4) = (column(0), column(1), column(2), column(3), column(4))
            for row in stride(from: 0, to: 25, by: 5) {
                state[row] ^= sum4 ^ rotate(sum1, 1)
                state[row + 1] ^= sum0 ^ rotate(sum2, 1)
                state[row + 2] ^= sum1 ^ rotate(sum3, 1)
                state[row + 3] ^= sum2 ^ rotate(sum4, 1)
                state[row + 4] ^= sum3 ^ rotate(sum0, 1)
            }
            var carried = state[1]
            for (lane, bits) in zip(Self.lanes, Self.rotations) {
                let next = state[lane]
                state[lane] = rotate(carried, bits)
                carried = next
            }
            for row in stride(from: 0, to: 25, by: 5) {
                let (old0, old1, old2, old3, old4) = (state[row], state[row + 1], state[row + 2], state[row + 3], state[row + 4])
                state[row] = old0 ^ (~old1 & old2)
                state[row + 1] = old1 ^ (~old2 & old3)
                state[row + 2] = old2 ^ (~old3 & old4)
                state[row + 3] = old3 ^ (~old4 & old0)
                state[row + 4] = old4 ^ (~old0 & old1)
            }
            state[0] ^= constant
        }
    }
}
