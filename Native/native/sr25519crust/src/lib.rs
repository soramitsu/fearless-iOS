// for enum variants
#![allow(unused_variables)]
#![allow(non_snake_case)]

extern crate schnorrkel;

// Copyright 2019 Soramitsu via https://github.com/Warchant/sr25519-crust
// Copyright 2019 Paritytech via https://github.com/paritytech/schnorrkel-js/
// Copyright 2019 @polkadot/wasm-schnorrkel authors & contributors
// This software may be modified and distributed under the terms
// of the Apache-2.0 license. See the LICENSE file for details.

// Originally developed (as a fork) in https://github.com/polkadot-js/schnorrkel-js/
// which was adopted from the initial https://github.com/paritytech/schnorrkel-js/
// forked at commit eff430ddc3090f56317c80654208b8298ef7ab3f

use std::os::raw::c_ulong;
use std::ptr;
use std::slice;

use schnorrkel::{
    context::signing_context,
    derive::{CHAIN_CODE_LENGTH, ChainCode, Derivation}, ExpansionMode, Keypair, MiniSecretKey, PublicKey,
    SecretKey, Signature, SignatureError, vrf::{VRFPreOut, VRFProof}};
use std::fmt::{Formatter, Error};

// cbindgen has an issue with macros, so define it outside,
// otherwise it would've been possible to avoid duplication of macro variant list
#[repr(C)]
#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash)]
pub enum Sr25519SignatureResult {
    Ok,
    EquationFalse,
    PointDecompressionError,
    ScalarFormatError,
    BytesLengthError,
    NotMarkedSchnorrkel,
    MuSigAbsent,
    MuSigInconsistent,
}

/// converts from schnorrkel::SignatureError
/// to Sr25519SignatureResult (which is exported to C header)
fn convert_error(err: &SignatureError) -> Sr25519SignatureResult {
    match err {
        SignatureError::EquationFalse => Sr25519SignatureResult::EquationFalse,
        // Preserve the legacy C enum layout while rejecting invalid public keys.
        SignatureError::InvalidKey => Sr25519SignatureResult::EquationFalse,
        SignatureError::PointDecompressionError => Sr25519SignatureResult::PointDecompressionError,
        SignatureError::ScalarFormatError => Sr25519SignatureResult::ScalarFormatError,
        SignatureError::BytesLengthError { name: _, description: _, length: _ }
        => Sr25519SignatureResult::BytesLengthError,
        SignatureError::MuSigAbsent { musig_stage: _ } => Sr25519SignatureResult::MuSigAbsent,
        SignatureError::MuSigInconsistent { musig_stage: _, duplicate: _ }
        => Sr25519SignatureResult::MuSigInconsistent,
        SignatureError::NotMarkedSchnorrkel => Sr25519SignatureResult::NotMarkedSchnorrkel
    }
}

// We must make sure that this is the same as declared in the substrate source code.
const SIGNING_CTX: &'static [u8] = b"substrate";
pub const BABE_VRF_PREFIX: &'static [u8] = b"substrate-babe-vrf";

/// ChainCode construction helper
fn create_cc(data: &[u8]) -> ChainCode {
    let mut cc = [0u8; CHAIN_CODE_LENGTH];

    cc.copy_from_slice(&data);

    ChainCode(cc)
}

// The helpers below return an error instead of panicking. A panic cannot
// unwind out of extern "C", so it aborts the app, and a panic message can
// reach crash logs. Their errors never carry key bytes.

/// Keypair helper function.
fn create_from_seed(seed: &[u8]) -> Result<Keypair, SignatureError> {
    MiniSecretKey::from_bytes(seed).map(|mini| mini.expand_to_keypair(ExpansionMode::Ed25519))
}

/// Keypair helper function. A keypair whose public half is not the public key
/// of its secret half is refused: signing with it gives signatures that do not
/// verify, and deriving from it gives an inconsistent child.
fn create_from_pair(pair: &[u8]) -> Result<Keypair, SignatureError> {
    let keypair = Keypair::from_bytes(pair)?;
    if keypair.secret.to_public() != keypair.public {
        return Err(SignatureError::InvalidKey);
    }
    Ok(keypair)
}

/// PublicKey helper
fn create_public(public: &[u8]) -> Result<PublicKey, SignatureError> {
    PublicKey::from_bytes(public)
}

/// SecretKey helper
fn create_secret(secret: &[u8]) -> Result<SecretKey, SignatureError> {
    SecretKey::from_bytes(secret)
}

/// Borrows a fixed-size input buffer, or returns None for a null pointer.
unsafe fn fixed_input<'a>(input: *const u8, length: c_ulong) -> Option<&'a [u8]> {
    if input.is_null() {
        None
    } else {
        Some(slice::from_raw_parts(input, length as usize))
    }
}

/// Borrows a message. A null pointer is accepted only for an empty message,
/// and the length must fit the 32-bit length of the Merlin transcript.
unsafe fn message_input<'a>(message: *const u8, length: c_ulong) -> Option<&'a [u8]> {
    if length == 0 {
        Some(&[][..])
    } else if message.is_null() || length > u32::MAX as c_ulong || length > isize::MAX as c_ulong {
        None
    } else {
        Some(slice::from_raw_parts(message, length as usize))
    }
}

/// Copies a result to its output buffer, or zeroes the buffer when there is
/// no result. A null output pointer is left alone.
unsafe fn write_output<const N: usize>(output: *mut u8, result: Option<[u8; N]>) {
    if output.is_null() {
        return;
    }
    match result {
        Some(bytes) => ptr::copy_nonoverlapping(bytes.as_ptr(), output, N),
        None => ptr::write_bytes(output, 0, N),
    }
}

/// Runs `body`, returning `on_panic` instead of unwinding into the C caller
/// if a dependency panics unexpectedly.
fn guard<R>(on_panic: R, body: impl FnOnce() -> R) -> R {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(body)).unwrap_or(on_panic)
}

/// The error reported when a pointer is null or a length is out of range.
fn invalid_argument() -> SignatureError {
    SignatureError::BytesLengthError {
        name: "argument",
        description: "A required pointer was null or a length was out of range.",
        length: 0,
    }
}

/// Size of input SEED for derivation, bytes
pub const SR25519_SEED_SIZE: c_ulong = 32;

/// Size of CHAINCODE, bytes
pub const SR25519_CHAINCODE_SIZE: c_ulong = 32;

/// Size of SR25519 PUBLIC KEY, bytes
pub const SR25519_PUBLIC_SIZE: c_ulong = 32;

/// Size of SR25519 PRIVATE (SECRET) KEY, which consists of [32 bytes key | 32 bytes nonce]
pub const SR25519_SECRET_SIZE: c_ulong = 64;

/// Size of SR25519 SIGNATURE, bytes
pub const SR25519_SIGNATURE_SIZE: c_ulong = 64;

/// Size of SR25519 KEYPAIR. [32 bytes key | 32 bytes nonce | 32 bytes public]
pub const SR25519_KEYPAIR_SIZE: c_ulong = 96;

/// Size of VRF output, bytes
pub const SR25519_VRF_OUTPUT_SIZE: c_ulong = 32;

/// Size of VRF proof, bytes
pub const SR25519_VRF_PROOF_SIZE: c_ulong = 64;

/// Size of VRF raw output, bytes
pub const SR25519_VRF_RAW_OUTPUT_SIZE: c_ulong = 16;

/// Size of VRF limit, bytes
pub const SR25519_VRF_THRESHOLD_SIZE: c_ulong = 16;

/// Check a public key without panicking.
///
/// * public_ptr: public key - input buffer of public_length bytes
/// * public_length: must be SR25519_PUBLIC_SIZE
///
/// * returns true only if the bytes encode a valid Ristretto point
#[no_mangle]
pub unsafe extern "C" fn sr25519_public_key_is_valid(
    public_ptr: *const u8,
    public_length: usize,
) -> bool {
    if public_ptr.is_null() || public_length != SR25519_PUBLIC_SIZE as usize {
        return false;
    }
    guard(false, || create_public(slice::from_raw_parts(public_ptr, public_length)).is_ok())
}

/// Check a secret key without panicking.
///
/// * secret_ptr: secret key [32b key | 32b nonce] - input buffer of secret_length bytes
/// * secret_length: must be SR25519_SECRET_SIZE
///
/// * returns true only if the key half is a canonical scalar
#[no_mangle]
pub unsafe extern "C" fn sr25519_secret_key_is_valid(
    secret_ptr: *const u8,
    secret_length: usize,
) -> bool {
    if secret_ptr.is_null() || secret_length != SR25519_SECRET_SIZE as usize {
        return false;
    }
    guard(false, || create_secret(slice::from_raw_parts(secret_ptr, secret_length)).is_ok())
}

/// Check a keypair without panicking.
///
/// * keypair_ptr: keypair [32b key | 32b nonce | 32b public] - input buffer of keypair_length bytes
/// * keypair_length: must be SR25519_KEYPAIR_SIZE
///
/// * returns true only if both halves are valid and the public half is the
///   public key of the secret half
#[no_mangle]
pub unsafe extern "C" fn sr25519_keypair_is_valid(
    keypair_ptr: *const u8,
    keypair_length: usize,
) -> bool {
    if keypair_ptr.is_null() || keypair_length != SR25519_KEYPAIR_SIZE as usize {
        return false;
    }
    guard(false, || create_from_pair(slice::from_raw_parts(keypair_ptr, keypair_length)).is_ok())
}

/// Convert an expanded Ed25519 secret into the SR25519 secret representation.
/// This legacy export is present in the original wallet binary.
/// If the input is null or not a valid secret, a non-null secret_out is zeroed.
#[no_mangle]
pub unsafe extern "C" fn sr25519_from_ed25519_bytes(
    secret_out: *mut u8,
    secret_ptr: *const u8,
) {
    let converted = guard(None, || {
        let secret = fixed_input(secret_ptr, SR25519_SECRET_SIZE)?;
        SecretKey::from_ed25519_bytes(secret).ok().map(|secret| secret.to_bytes())
    });
    write_output(secret_out, converted);
}

/// Convert an SR25519 secret into the expanded Ed25519 representation.
/// This legacy export is present in the original wallet binary.
/// If the input is null or not a valid secret, a non-null secret_out is zeroed.
#[no_mangle]
pub unsafe extern "C" fn sr25519_to_ed25519_bytes(
    secret_out: *mut u8,
    secret_ptr: *const u8,
) {
    let converted = guard(None, || {
        let secret = fixed_input(secret_ptr, SR25519_SECRET_SIZE)?;
        create_secret(secret).ok().map(|secret| secret.to_ed25519_bytes())
    });
    write_output(secret_out, converted);
}

/// Perform a derivation on a secret
///
/// * keypair_out: pre-allocated output buffer of SR25519_KEYPAIR_SIZE bytes
/// * pair_ptr: existing keypair - input buffer of SR25519_KEYPAIR_SIZE bytes
/// * cc_ptr: chaincode - input buffer of SR25519_CHAINCODE_SIZE bytes
///
/// If an input is null or the keypair is invalid, a non-null keypair_out is zeroed.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_derive_keypair_hard(
    keypair_out: *mut u8,
    pair_ptr: *const u8,
    cc_ptr: *const u8,
) {
    let derived = guard(None, || {
        let pair = create_from_pair(fixed_input(pair_ptr, SR25519_KEYPAIR_SIZE)?).ok()?;
        let cc = fixed_input(cc_ptr, SR25519_CHAINCODE_SIZE)?;
        let kp = pair
            .secret
            .hard_derive_mini_secret_key(Some(create_cc(cc)), &[])
            .0
            .expand_to_keypair(ExpansionMode::Ed25519);
        Some(kp.to_bytes())
    });
    write_output(keypair_out, derived);
}

/// Perform a derivation on a secret
///
/// * keypair_out: pre-allocated output buffer of SR25519_KEYPAIR_SIZE bytes
/// * pair_ptr: existing keypair - input buffer of SR25519_KEYPAIR_SIZE bytes
/// * cc_ptr: chaincode - input buffer of SR25519_CHAINCODE_SIZE bytes
///
/// If an input is null or the keypair is invalid, a non-null keypair_out is zeroed.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_derive_keypair_soft(
    keypair_out: *mut u8,
    pair_ptr: *const u8,
    cc_ptr: *const u8,
) {
    let derived = guard(None, || {
        let pair = create_from_pair(fixed_input(pair_ptr, SR25519_KEYPAIR_SIZE)?).ok()?;
        let cc = fixed_input(cc_ptr, SR25519_CHAINCODE_SIZE)?;
        Some(pair.derived_key_simple(create_cc(cc), &[]).0.to_bytes())
    });
    write_output(keypair_out, derived);
}

/// Perform a derivation on a publicKey
///
/// * pubkey_out: pre-allocated output buffer of SR25519_PUBLIC_SIZE bytes
/// * public_ptr: public key - input buffer of SR25519_PUBLIC_SIZE bytes
/// * cc_ptr: chaincode - input buffer of SR25519_CHAINCODE_SIZE bytes
///
/// If an input is null or the public key is invalid, a non-null pubkey_out is zeroed.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_derive_public_soft(
    pubkey_out: *mut u8,
    public_ptr: *const u8,
    cc_ptr: *const u8,
) {
    let derived = guard(None, || {
        let public = create_public(fixed_input(public_ptr, SR25519_PUBLIC_SIZE)?).ok()?;
        let cc = fixed_input(cc_ptr, SR25519_CHAINCODE_SIZE)?;
        Some(public.derived_key_simple(create_cc(cc), &[]).0.to_bytes())
    });
    write_output(pubkey_out, derived);
}

/// Generate a key pair.
///
/// * keypair_out: keypair [32b key | 32b nonce | 32b public], pre-allocated output buffer of SR25519_KEYPAIR_SIZE bytes
/// * seed: generation seed - input buffer of SR25519_SEED_SIZE bytes
///
/// If the seed is null, a non-null keypair_out is zeroed.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_keypair_from_seed(keypair_out: *mut u8, seed_ptr: *const u8) {
    let keypair = guard(None, || {
        let seed = fixed_input(seed_ptr, SR25519_SEED_SIZE)?;
        create_from_seed(seed).ok().map(|kp| kp.to_bytes())
    });
    write_output(keypair_out, keypair);
}

/// Sign a message
///
/// The combination of both public and private key must be provided.
/// This is effectively equivalent to a keypair.
///
/// * signature_out: output buffer of ED25519_SIGNATURE_SIZE bytes
/// * public_ptr: public key - input buffer of SR25519_PUBLIC_SIZE bytes
/// * secret_ptr: private key (secret) - input buffer of SR25519_SECRET_SIZE bytes
/// * message_ptr: Arbitrary message; input buffer of size message_length
/// * message_length: Length of a message
///
/// If a key is null or invalid, the public key is not the secret's own, or the
/// message is null with a nonzero length, a non-null signature_out is zeroed.
/// Prefer sr25519_sign_checked.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_sign(
    signature_out: *mut u8,
    public_ptr: *const u8,
    secret_ptr: *const u8,
    message_ptr: *const u8,
    message_length: c_ulong,
) {
    let signature = guard(None, || {
        let public = create_public(fixed_input(public_ptr, SR25519_PUBLIC_SIZE)?).ok()?;
        let secret = create_secret(fixed_input(secret_ptr, SR25519_SECRET_SIZE)?).ok()?;
        if secret.to_public() != public {
            return None;
        }
        let message = message_input(message_ptr, message_length)?;
        Some(secret.sign_simple(SIGNING_CTX, message, &public).to_bytes())
    });
    write_output(signature_out, signature);
}

/// Checked signing result. The existing `sr25519_sign` ABI remains unchanged.
#[repr(C)]
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Sr25519SignResult {
    Sr25519SignOk = 0,
    Sr25519SignInvalidArgument = 1,
    Sr25519SignInvalidSecret = 2,
    Sr25519SignInvalidPublic = 3,
    Sr25519SignMismatchedKeypair = 4,
    Sr25519SignInternalError = 5,
}

/// Sign without unwinding through the C ABI. Every buffer size is explicit.
/// `message_ptr` may be null only when `message_length` is zero, and the
/// message must fit the 32-bit length of the Merlin transcript. On failure,
/// the first SR25519_SIGNATURE_SIZE bytes of a valid output buffer are zeroed.
#[no_mangle]
pub unsafe extern "C" fn sr25519_sign_checked(
    signature_out: *mut u8,
    signature_out_length: usize,
    public_ptr: *const u8,
    public_length: usize,
    secret_ptr: *const u8,
    secret_length: usize,
    message_ptr: *const u8,
    message_length: usize,
) -> Sr25519SignResult {
    let signature_length = SR25519_SIGNATURE_SIZE as usize;
    if signature_out.is_null() || signature_out_length < signature_length {
        return Sr25519SignResult::Sr25519SignInvalidArgument;
    }
    ptr::write_bytes(signature_out, 0, signature_length);
    if public_ptr.is_null() || public_length != SR25519_PUBLIC_SIZE as usize
        || secret_ptr.is_null() || secret_length != SR25519_SECRET_SIZE as usize
        || (message_ptr.is_null() && message_length != 0)
        || message_length as u64 > u32::MAX as u64
    {
        return Sr25519SignResult::Sr25519SignInvalidArgument;
    }

    let sign = || {
        let public_bytes = slice::from_raw_parts(public_ptr, public_length);
        let secret_bytes = slice::from_raw_parts(secret_ptr, secret_length);
        let message = if message_length == 0 {
            &[][..]
        } else {
            slice::from_raw_parts(message_ptr, message_length)
        };
        let secret = match SecretKey::from_bytes(secret_bytes) {
            Ok(secret) => secret,
            Err(_) => return Sr25519SignResult::Sr25519SignInvalidSecret,
        };
        let public = match PublicKey::from_bytes(public_bytes) {
            Ok(public) => public,
            Err(_) => return Sr25519SignResult::Sr25519SignInvalidPublic,
        };
        if secret.to_public() != public {
            return Sr25519SignResult::Sr25519SignMismatchedKeypair;
        }

        let signature = secret.sign_simple(SIGNING_CTX, message, &public);
        ptr::copy_nonoverlapping(signature.to_bytes().as_ptr(), signature_out, signature_length);
        Sr25519SignResult::Sr25519SignOk
    };
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(sign)) {
        Ok(result) => result,
        Err(_) => {
            ptr::write_bytes(signature_out, 0, signature_length);
            Sr25519SignResult::Sr25519SignInternalError
        }
    }
}

/// Verify a message and its corresponding against a public key;
///
/// * signature_ptr: verify this signature
/// * message_ptr: Arbitrary message; input buffer of message_length bytes
/// * message_length: Message size
/// * public_ptr: verify with this public key; input buffer of SR25519_PUBLIC_SIZE bytes
///
/// * returned true if signature is valid, false otherwise
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_verify(
    signature_ptr: *const u8,
    message_ptr: *const u8,
    message_length: c_ulong,
    public_ptr: *const u8,
) -> bool {
    // The Merlin transcript uses a 32-bit length. The two fixed buffers
    // must point to live, readable storage for the duration of this call.
    if signature_ptr.is_null() || public_ptr.is_null()
        || (message_length != 0 && message_ptr.is_null())
        || message_length > u32::MAX as c_ulong
        || message_length > isize::MAX as c_ulong
    {
        return false;
    }

    let public = slice::from_raw_parts(public_ptr, SR25519_PUBLIC_SIZE as usize);
    let signature = slice::from_raw_parts(signature_ptr, SR25519_SIGNATURE_SIZE as usize);
    let message = if message_length == 0 {
        &[][..]
    } else {
        slice::from_raw_parts(message_ptr, message_length as usize)
    };
    let signature = match Signature::from_bytes(signature) {
        Ok(signature) => signature,
        Err(_) => return false,
    };
    let public = match PublicKey::from_bytes(public) {
        Ok(public) => public,
        Err(_) => return false,
    };

    public.verify_simple(SIGNING_CTX, message, &signature).is_ok()
}

#[repr(C)]
pub struct VrfResult {
    pub result: Sr25519SignatureResult,
    pub is_less: bool,
}

impl VrfResult {
    fn create_err(err: &SignatureError) -> VrfResult {
        VrfResult { is_less: false, result: convert_error(&err) }
    }

    fn create_val(is_less: bool) -> VrfResult {
        VrfResult { is_less, result: Sr25519SignatureResult::Ok }
    }
}

impl std::fmt::Debug for VrfResult {
    fn fmt(&self, f: &mut Formatter<'_>) -> Result<(), Error> {
        f.write_str("VrfResult { ")?;
        f.write_str(self.is_less.to_string().as_str())?;
        f.write_str(", ")?;
        write!(f, "{:?}", self.result)?;
        f.write_str(" }")?;
        Result::Ok(())
    }
}

/// Sign the provided message using a Verifiable Random Function and
/// if the result is less than \param limit provide the proof
/// @param out_and_proof_ptr pointer to output array, where the VRF out and proof will be written
/// @param keypair_ptr byte representation of the keypair that will be used during signing
/// @param message_ptr byte array to be signed
/// @param limit_ptr byte array, must be 16 bytes long
///
/// On a null input or an invalid keypair, a non-null out_and_proof_ptr is
/// zeroed and the result carries the error.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_vrf_sign_if_less(
    out_and_proof_ptr: *mut u8,
    keypair_ptr: *const u8,
    message_ptr: *const u8,
    message_length: c_ulong,
    limit_ptr: *const u8,
) -> VrfResult {
    if out_and_proof_ptr.is_null() {
        return VrfResult::create_err(&invalid_argument());
    }

    let sign = || {
        let (keypair_bytes, message, limit) = match (
            fixed_input(keypair_ptr, SR25519_KEYPAIR_SIZE),
            message_input(message_ptr, message_length),
            fixed_input(limit_ptr, SR25519_VRF_THRESHOLD_SIZE),
        ) {
            (Some(keypair), Some(message), Some(limit)) => (keypair, message, limit),
            _ => return VrfResult::create_err(&invalid_argument()),
        };
        let keypair = match create_from_pair(keypair_bytes) {
            Ok(keypair) => keypair,
            Err(err) => return VrfResult::create_err(&err),
        };

        let mut limit_arr: [u8; SR25519_VRF_THRESHOLD_SIZE as usize] = Default::default();
        limit_arr.copy_from_slice(&limit[0..SR25519_VRF_THRESHOLD_SIZE as usize]);

        let (io, proof, _) =
            keypair.vrf_sign(
                signing_context(SIGNING_CTX).bytes(message));
        let limit_int = u128::from_le_bytes(limit_arr);

        let raw_out_bytes = io.make_bytes::<[u8; SR25519_VRF_RAW_OUTPUT_SIZE as usize]>(BABE_VRF_PREFIX);
        let check = u128::from_le_bytes(raw_out_bytes) < limit_int;

        ptr::copy(io.to_preout().as_bytes().as_ptr(), out_and_proof_ptr, SR25519_VRF_OUTPUT_SIZE as usize);
        ptr::copy(proof.to_bytes().as_ptr(), out_and_proof_ptr.add(SR25519_VRF_OUTPUT_SIZE as usize), SR25519_VRF_PROOF_SIZE as usize);
        VrfResult::create_val(check)
    };
    // The output is written last, so an input that shares its buffer is read first.
    let result = guard(VrfResult::create_err(&SignatureError::EquationFalse), sign);
    if result.result != Sr25519SignatureResult::Ok {
        let out_and_proof_length = (SR25519_VRF_OUTPUT_SIZE + SR25519_VRF_PROOF_SIZE) as usize;
        ptr::write_bytes(out_and_proof_ptr, 0, out_and_proof_length);
    }
    result
}

/// Verify a signature produced by a VRF with its original input and the corresponding proof and
/// check if the result of the function is less than the threshold.
/// @note If errors, is_less field of the returned structure is not meant to contain a valid value
/// @param public_key_ptr byte representation of the public key that was used to sign the message
/// @param message_ptr the orignal signed message
/// @param output_ptr the signature
/// @param proof_ptr the proof of the signature
/// @param threshold_ptr the threshold to be compared against
/// A null input or an invalid public key returns an error result.
#[allow(unused_attributes)]
#[no_mangle]
pub unsafe extern "C" fn sr25519_vrf_verify(
    public_key_ptr: *const u8,
    message_ptr: *const u8,
    message_length: c_ulong,
    output_ptr: *const u8,
    proof_ptr: *const u8,
    threshold_ptr: *const u8,
) -> VrfResult {
    let verify = || {
        let (public_key, message, output, proof, threshold) = match (
            fixed_input(public_key_ptr, SR25519_PUBLIC_SIZE),
            message_input(message_ptr, message_length),
            fixed_input(output_ptr, SR25519_VRF_OUTPUT_SIZE),
            fixed_input(proof_ptr, SR25519_VRF_PROOF_SIZE),
            fixed_input(threshold_ptr, SR25519_VRF_THRESHOLD_SIZE),
        ) {
            (Some(public_key), Some(message), Some(output), Some(proof), Some(threshold)) =>
                (public_key, message, output, proof, threshold),
            _ => return VrfResult::create_err(&invalid_argument()),
        };
        let public_key = match create_public(public_key) {
            Ok(public_key) => public_key,
            Err(err) => return VrfResult::create_err(&err),
        };
        let ctx = signing_context(SIGNING_CTX).bytes(message);
        let given_out = match VRFPreOut::from_bytes(output) {
            Ok(val) => val,
            Err(err) => return VrfResult::create_err(&err)
        };
        let given_proof = match VRFProof::from_bytes(proof) {
            Ok(val) => val,
            Err(err) => return VrfResult::create_err(&err)
        };
        let (in_out, proof) =
            match public_key.vrf_verify(ctx.clone(), &given_out, &given_proof) {
                Ok(val) => val,
                Err(err) => return VrfResult::create_err(&err)
            };
        let raw_output = in_out.make_bytes::<[u8; SR25519_VRF_RAW_OUTPUT_SIZE as usize]>(BABE_VRF_PREFIX);

        let mut threshold_arr: [u8; SR25519_VRF_THRESHOLD_SIZE as usize] = Default::default();
        threshold_arr.copy_from_slice(&threshold[0..SR25519_VRF_THRESHOLD_SIZE as usize]);
        let threshold_int = u128::from_le_bytes(threshold_arr);

        let check = u128::from_le_bytes(raw_output) < threshold_int;

        let decomp_proof = match
            proof.shorten_vrf(&public_key, ctx.clone(), &in_out.to_preout()) {
            Ok(val) => val,
            Err(e) => return VrfResult::create_err(&e)
        };
        if in_out.to_preout() == given_out &&
            decomp_proof == given_proof {
            VrfResult::create_val(check)
        } else {
            VrfResult::create_err(&SignatureError::EquationFalse)
        }
    };
    guard(VrfResult::create_err(&SignatureError::EquationFalse), verify)
}

#[cfg(test)]
pub mod tests {
    extern crate rand;
    extern crate schnorrkel;

    use super::*;

    use hex_literal::hex;
    use schnorrkel::{KEYPAIR_LENGTH, SECRET_KEY_LENGTH, SIGNATURE_LENGTH};

    fn generate_random_seed() -> Vec<u8> {
        (0..32).map(|_| rand::random::<u8>()).collect()
    }

    #[test]
    fn invalid_key_error_preserves_legacy_c_failure_code() {
        assert_eq!(convert_error(&SignatureError::InvalidKey), Sr25519SignatureResult::EquationFalse);
    }

    #[test]
    fn can_create_keypair() {
        let seed = generate_random_seed();
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };

        assert_eq!(keypair.len(), KEYPAIR_LENGTH);
    }

    #[test]
    fn creates_pair_from_known() {
        let seed = hex!("fac7959dbfe72f052e5a0c3c8d6530f202b02fd8f9f5ca3580ec8deb7797479e");
        let expected = hex!("46ebddef8cd9bb167dc30878d7113b7e168e6f0646beffd77d69d39bad76b47a");
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        let public = &keypair[SECRET_KEY_LENGTH..KEYPAIR_LENGTH];

        assert_eq!(public, expected);
    }

    #[test]
    fn can_sign_message() {
        let seed = generate_random_seed();
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        let private = &keypair[0..SECRET_KEY_LENGTH];
        let public = &keypair[SECRET_KEY_LENGTH..KEYPAIR_LENGTH];
        let message = b"this is a message";

        let mut signature = [0u8; SR25519_SIGNATURE_SIZE as usize];
        unsafe {
            sr25519_sign(
                signature.as_mut_ptr(),
                public.as_ptr(),
                private.as_ptr(),
                message.as_ptr(),
                message.len() as c_ulong,
            )
        };

        assert_eq!(signature.len(), SIGNATURE_LENGTH);
    }

    #[test]
    fn can_verify_message() {
        let seed = generate_random_seed();
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        let private = &keypair[0..SECRET_KEY_LENGTH];
        let public = &keypair[SECRET_KEY_LENGTH..KEYPAIR_LENGTH];
        let message = b"this is a message";
        let mut signature = [0u8; SR25519_SIGNATURE_SIZE as usize];
        unsafe {
            sr25519_sign(
                signature.as_mut_ptr(),
                public.as_ptr(),
                private.as_ptr(),
                message.as_ptr(),
                message.len() as c_ulong,
            )
        };
        let is_valid = unsafe {
            sr25519_verify(
                signature.as_ptr(),
                message.as_ptr(),
                message.len() as c_ulong,
                public.as_ptr(),
            )
        };

        assert!(is_valid);
    }

    #[test]
    fn checked_sign_rejects_malformed_keys_without_aborting() {
        let seed = [42u8; SR25519_SEED_SIZE as usize];
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        let (secret, public) = keypair.split_at(SR25519_SECRET_SIZE as usize);
        let message = b"checked signing";
        let mut signature = [0x55u8; SR25519_SIGNATURE_SIZE as usize];
        let malformed_secret = [0xffu8; SR25519_SECRET_SIZE as usize];
        let malformed_public = [0xffu8; SR25519_PUBLIC_SIZE as usize];

        let sign = |secret: &[u8], public: &[u8], signature: &mut [u8]| unsafe {
            sr25519_sign_checked(
                signature.as_mut_ptr(), signature.len(),
                public.as_ptr(), public.len(),
                secret.as_ptr(), secret.len(),
                message.as_ptr(), message.len(),
            )
        };
        assert_eq!(sign(&malformed_secret, public, &mut signature),
                   Sr25519SignResult::Sr25519SignInvalidSecret);
        assert_eq!(signature, [0u8; SR25519_SIGNATURE_SIZE as usize]);
        signature.fill(0x55);
        assert_eq!(sign(secret, &malformed_public, &mut signature),
                   Sr25519SignResult::Sr25519SignInvalidPublic);
        assert_eq!(signature, [0u8; SR25519_SIGNATURE_SIZE as usize]);

        assert_eq!(sign(secret, public, &mut signature),
                   Sr25519SignResult::Sr25519SignOk);
        assert!(unsafe { sr25519_verify(signature.as_ptr(), message.as_ptr(),
                                       message.len() as c_ulong, public.as_ptr()) });
    }


    fn signed_empty_message() -> ([u8; SR25519_PUBLIC_SIZE as usize], [u8; SR25519_SIGNATURE_SIZE as usize]) {
        let seed = [7u8; SR25519_SEED_SIZE as usize];
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        let (secret, public) = keypair.split_at(SR25519_SECRET_SIZE as usize);
        let message: &[u8] = b"";
        let mut signature = [0u8; SR25519_SIGNATURE_SIZE as usize];
        unsafe {
            sr25519_sign(signature.as_mut_ptr(), public.as_ptr(), secret.as_ptr(),
                         message.as_ptr(), 0)
        };
        let mut public_bytes = [0u8; SR25519_PUBLIC_SIZE as usize];
        public_bytes.copy_from_slice(public);
        (public_bytes, signature)
    }

    #[test]
    fn verify_accepts_empty_message_from_a_null_pointer() {
        // An empty NSData may hand over a null bytes pointer, so length zero must not read it.
        let (public, signature) = signed_empty_message();
        assert!(unsafe { sr25519_verify(signature.as_ptr(), ptr::null(), 0, public.as_ptr()) });

        let mut altered = signature;
        altered[0] ^= 1;
        assert!(!unsafe { sr25519_verify(altered.as_ptr(), ptr::null(), 0, public.as_ptr()) });
    }

    #[test]
    fn verify_rejects_malformed_public_key_without_aborting() {
        // A panic cannot cross extern "C", so a bad key from a peer must be a plain false.
        let (_, signature) = signed_empty_message();
        let malformed_public = [0xffu8; SR25519_PUBLIC_SIZE as usize];
        let message = b"checked verification";
        assert!(!unsafe { sr25519_verify(signature.as_ptr(), message.as_ptr(),
                                        message.len() as c_ulong, malformed_public.as_ptr()) });
        assert!(!unsafe { sr25519_verify(signature.as_ptr(), ptr::null(), 0,
                                        malformed_public.as_ptr()) });
    }

    #[test]
    fn verify_rejects_missing_inputs() {
        let (public, signature) = signed_empty_message();
        assert!(!unsafe { sr25519_verify(ptr::null(), ptr::null(), 0, public.as_ptr()) });
        assert!(!unsafe { sr25519_verify(signature.as_ptr(), ptr::null(), 0, ptr::null()) });
        assert!(!unsafe { sr25519_verify(signature.as_ptr(), ptr::null(), 1, public.as_ptr()) });
        let message = [0u8; 1];
        assert!(!unsafe { sr25519_verify(signature.as_ptr(), message.as_ptr(),
                                        u32::MAX as c_ulong + 1, public.as_ptr()) });
    }

    #[test]
    fn soft_derives_pair() {
        let cc = hex!("0c666f6f00000000000000000000000000000000000000000000000000000000"); // foo
        let seed = hex!("fac7959dbfe72f052e5a0c3c8d6530f202b02fd8f9f5ca3580ec8deb7797479e");
        let expected = hex!("40b9675df90efa6069ff623b0fdfcf706cd47ca7452a5056c7ad58194d23440a");
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        let mut derived = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        unsafe { sr25519_derive_keypair_soft(derived.as_mut_ptr(), keypair.as_ptr(), cc.as_ptr()) };
        let public = &derived[SECRET_KEY_LENGTH..KEYPAIR_LENGTH];

        assert_eq!(public, expected);
    }

    #[test]
    fn soft_derives_public() {
        let cc = hex!("0c666f6f00000000000000000000000000000000000000000000000000000000"); // foo
        let public = hex!("46ebddef8cd9bb167dc30878d7113b7e168e6f0646beffd77d69d39bad76b47a");
        let expected = hex!("40b9675df90efa6069ff623b0fdfcf706cd47ca7452a5056c7ad58194d23440a");
        let mut derived = [0u8; SR25519_PUBLIC_SIZE as usize];
        unsafe { sr25519_derive_public_soft(derived.as_mut_ptr(), public.as_ptr(), cc.as_ptr()) };

        assert_eq!(derived, expected);
    }

    #[test]
    fn hard_derives_pair() {
        let cc = hex!("14416c6963650000000000000000000000000000000000000000000000000000"); // Alice
        let seed = hex!("fac7959dbfe72f052e5a0c3c8d6530f202b02fd8f9f5ca3580ec8deb7797479e");
        let expected = hex!("d43593c715fdd31c61141abd04a99fd6822c8558854ccde39a5684e7a56da27d");
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        let mut derived = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_derive_keypair_hard(derived.as_mut_ptr(), keypair.as_ptr(), cc.as_ptr()) };
        let public = &derived[SECRET_KEY_LENGTH..KEYPAIR_LENGTH];

        assert_eq!(public, expected);
    }

    #[test]
    fn vrf_verify() {
        let seed = generate_random_seed();
        let mut keypair_bytes = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair_bytes.as_mut_ptr(), seed.as_ptr()) };
        let private = &keypair_bytes[0..SECRET_KEY_LENGTH];
        let public = &keypair_bytes[SECRET_KEY_LENGTH..KEYPAIR_LENGTH];
        let message = b"Hello, world!";

        let keypair = Keypair::from_bytes(&keypair_bytes).expect("Keypair creation error");
        let ctx = signing_context(SIGNING_CTX).bytes(message);
        let (io, proof, _) = keypair.vrf_sign(ctx.clone());
        let (io_, proof_) = keypair.public.vrf_verify(ctx.clone(), &io.to_preout(), &proof).expect("Verification error");
        assert_eq!(io_, io);
        let decomp_proof = proof_.shorten_vrf(
            &keypair.public, ctx.clone(), &io.to_preout()).expect("Shorten VRF");
        assert_eq!(proof, decomp_proof);
        unsafe {
            let threshold_bytes = [0u8; SR25519_VRF_THRESHOLD_SIZE as usize];
            let res = sr25519_vrf_verify(public.as_ptr(),
                                         message.as_ptr(), message.len() as c_ulong,
                                         io.as_output_bytes().as_ptr(),
                                         proof.to_bytes().as_ptr(), threshold_bytes.as_ptr());
            assert_eq!(res.result, Sr25519SignatureResult::Ok);
        }
    }
}

/// Every export must refuse invalid input by returning. A panic cannot unwind
/// out of extern "C", so it aborts the app, and its message can reach logs.
#[cfg(test)]
mod invalid_input_tests {
    use super::*;

    use hex_literal::hex;
    use std::cell::Cell;
    use std::sync::Once;

    /// Bytes written to output buffers before a call, to show they are zeroed.
    const FILL: u8 = 0x55;
    /// The group order l. A secret scalar must be below l, so this is not canonical.
    const ORDER: [u8; 32] = hex!("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010");
    /// l - 1, the largest canonical scalar.
    const ORDER_MINUS_ONE: [u8; 32] = hex!("ecd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010");
    /// A canonical, non-negative field element whose x^2 is not a square, so it
    /// is not a Ristretto point (RFC 9496, invalid encodings).
    const NON_POINT: [u8; 32] = hex!("26948d35ca62e643e26a83177332e6b6afeb9d08e4268b650f1f5bbd8d81d371");
    /// Not a canonical field element.
    const MALFORMED_PUBLIC: [u8; 32] = [0xff; 32];

    thread_local! {
        static PANICS: Cell<usize> = Cell::new(0);
    }

    /// Runs `body` and fails if anything panicked on this thread, even if the
    /// panic was caught before it reached the C boundary.
    fn without_panic<R>(body: impl FnOnce() -> R) -> R {
        static HOOK: Once = Once::new();
        HOOK.call_once(|| {
            let previous = std::panic::take_hook();
            std::panic::set_hook(Box::new(move |info| {
                PANICS.with(|count| count.set(count.get() + 1));
                previous(info);
            }));
        });
        let before = PANICS.with(Cell::get);
        let result = body();
        assert_eq!(PANICS.with(Cell::get), before, "an export panicked on invalid input");
        result
    }

    fn valid_keypair() -> [u8; SR25519_KEYPAIR_SIZE as usize] {
        let seed = [7u8; SR25519_SEED_SIZE as usize];
        let mut keypair = [0u8; SR25519_KEYPAIR_SIZE as usize];
        unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), seed.as_ptr()) };
        keypair
    }

    fn with_secret_key(key: [u8; 32]) -> [u8; SR25519_KEYPAIR_SIZE as usize] {
        let mut keypair = valid_keypair();
        keypair[..32].copy_from_slice(&key);
        keypair
    }

    fn with_public(public: [u8; 32]) -> [u8; SR25519_KEYPAIR_SIZE as usize] {
        let mut keypair = valid_keypair();
        keypair[SR25519_SECRET_SIZE as usize..].copy_from_slice(&public);
        keypair
    }

    /// A keypair whose halves both parse but do not belong together: the
    /// public half is the valid keypair's, the secret is another valid scalar.
    fn mismatched_keypair() -> [u8; SR25519_KEYPAIR_SIZE as usize] {
        with_secret_key(ORDER_MINUS_ONE)
    }

    fn secret_with_key(key: [u8; 32]) -> [u8; SR25519_SECRET_SIZE as usize] {
        let mut secret = [0u8; SR25519_SECRET_SIZE as usize];
        secret[..32].copy_from_slice(&key);
        secret
    }

    #[test]
    fn public_key_validity_matches_schnorrkel() {
        // NON_POINT is even and below p, so only the square-root step rejects it.
        assert!(NON_POINT[0] & 1 == 0 && NON_POINT[31] < 0x7f);
        assert!(PublicKey::from_bytes(&NON_POINT).is_err());

        let keypair = valid_keypair();
        let public = &keypair[SR25519_SECRET_SIZE as usize..];
        without_panic(|| unsafe {
            assert!(sr25519_public_key_is_valid(public.as_ptr(), public.len()));
            assert!(!sr25519_public_key_is_valid(NON_POINT.as_ptr(), NON_POINT.len()));
            assert!(!sr25519_public_key_is_valid(MALFORMED_PUBLIC.as_ptr(), MALFORMED_PUBLIC.len()));
            assert!(!sr25519_public_key_is_valid(public.as_ptr(), public.len() - 1));
            assert!(!sr25519_public_key_is_valid(keypair.as_ptr(), public.len() + 1));
            assert!(!sr25519_public_key_is_valid(ptr::null(), public.len()));
        });
    }

    #[test]
    fn secret_key_validity_matches_schnorrkel() {
        let keypair = valid_keypair();
        let secret = &keypair[..SR25519_SECRET_SIZE as usize];
        let boundary = secret_with_key(ORDER_MINUS_ONE);
        let non_canonical = secret_with_key(ORDER);
        let malformed = [0xffu8; SR25519_SECRET_SIZE as usize];
        without_panic(|| unsafe {
            assert!(sr25519_secret_key_is_valid(secret.as_ptr(), secret.len()));
            assert!(sr25519_secret_key_is_valid(boundary.as_ptr(), boundary.len()));
            assert!(!sr25519_secret_key_is_valid(non_canonical.as_ptr(), non_canonical.len()));
            assert!(!sr25519_secret_key_is_valid(malformed.as_ptr(), malformed.len()));
            assert!(!sr25519_secret_key_is_valid(secret.as_ptr(), secret.len() - 1));
            assert!(!sr25519_secret_key_is_valid(keypair.as_ptr(), secret.len() + 1));
            assert!(!sr25519_secret_key_is_valid(ptr::null(), secret.len()));
        });
    }

    #[test]
    fn keypair_validity_matches_schnorrkel() {
        let keypair = valid_keypair();
        let non_canonical = with_secret_key(ORDER);
        let non_point = with_public(NON_POINT);
        // Both halves parse, but the public half belongs to another secret.
        let mismatched = with_secret_key(ORDER_MINUS_ONE);
        without_panic(|| unsafe {
            assert!(sr25519_keypair_is_valid(keypair.as_ptr(), keypair.len()));
            assert!(!sr25519_keypair_is_valid(mismatched.as_ptr(), mismatched.len()));
            assert!(!sr25519_keypair_is_valid(non_canonical.as_ptr(), non_canonical.len()));
            assert!(!sr25519_keypair_is_valid(non_point.as_ptr(), non_point.len()));
            assert!(!sr25519_keypair_is_valid(keypair.as_ptr(), keypair.len() - 1));
            assert!(!sr25519_keypair_is_valid(ptr::null(), keypair.len()));
        });
    }

    #[test]
    fn keypair_from_seed_zeroes_output_for_a_missing_seed() {
        let mut keypair = [FILL; SR25519_KEYPAIR_SIZE as usize];
        without_panic(|| unsafe { sr25519_keypair_from_seed(keypair.as_mut_ptr(), ptr::null()) });
        assert_eq!(keypair, [0u8; SR25519_KEYPAIR_SIZE as usize]);
        let seed = [7u8; SR25519_SEED_SIZE as usize];
        without_panic(|| unsafe { sr25519_keypair_from_seed(ptr::null_mut(), seed.as_ptr()) });
    }

    fn derive_keypair(
        derive: unsafe extern "C" fn(*mut u8, *const u8, *const u8),
        parent: *const u8,
        cc: *const u8,
    ) -> [u8; SR25519_KEYPAIR_SIZE as usize] {
        let mut keypair = [FILL; SR25519_KEYPAIR_SIZE as usize];
        without_panic(|| unsafe { derive(keypair.as_mut_ptr(), parent, cc) });
        keypair
    }

    fn assert_derivation_refuses_invalid_parents(
        derive: unsafe extern "C" fn(*mut u8, *const u8, *const u8),
    ) {
        let zero = [0u8; SR25519_KEYPAIR_SIZE as usize];
        let cc = [1u8; SR25519_CHAINCODE_SIZE as usize];
        let valid = valid_keypair();
        for parent in &[with_secret_key(ORDER), with_secret_key([0xff; 32]),
                        with_public(NON_POINT), with_public(MALFORMED_PUBLIC),
                        mismatched_keypair()] {
            assert_eq!(derive_keypair(derive, parent.as_ptr(), cc.as_ptr()), zero);
        }
        assert_eq!(derive_keypair(derive, ptr::null(), cc.as_ptr()), zero);
        assert_eq!(derive_keypair(derive, valid.as_ptr(), ptr::null()), zero);
        assert_ne!(derive_keypair(derive, valid.as_ptr(), cc.as_ptr()), zero);
        without_panic(|| unsafe { derive(ptr::null_mut(), valid.as_ptr(), cc.as_ptr()) });
    }

    #[test]
    fn derive_keypair_hard_zeroes_output_for_an_invalid_parent() {
        assert_derivation_refuses_invalid_parents(sr25519_derive_keypair_hard);
    }

    #[test]
    fn derive_keypair_soft_zeroes_output_for_an_invalid_parent() {
        assert_derivation_refuses_invalid_parents(sr25519_derive_keypair_soft);
    }

    #[test]
    fn derive_public_soft_zeroes_output_for_an_invalid_public_key() {
        let derive = |public: *const u8, cc: *const u8| {
            let mut derived = [FILL; SR25519_PUBLIC_SIZE as usize];
            without_panic(|| unsafe { sr25519_derive_public_soft(derived.as_mut_ptr(), public, cc) });
            derived
        };
        let zero = [0u8; SR25519_PUBLIC_SIZE as usize];
        let cc = [1u8; SR25519_CHAINCODE_SIZE as usize];
        let keypair = valid_keypair();
        let public = &keypair[SR25519_SECRET_SIZE as usize..];
        assert_eq!(derive(NON_POINT.as_ptr(), cc.as_ptr()), zero);
        assert_eq!(derive(MALFORMED_PUBLIC.as_ptr(), cc.as_ptr()), zero);
        assert_eq!(derive(ptr::null(), cc.as_ptr()), zero);
        assert_eq!(derive(public.as_ptr(), ptr::null()), zero);
        assert_ne!(derive(public.as_ptr(), cc.as_ptr()), zero);
        without_panic(|| unsafe { sr25519_derive_public_soft(ptr::null_mut(), public.as_ptr(), cc.as_ptr()) });
    }

    #[test]
    fn sign_zeroes_output_for_invalid_keys_or_message() {
        let sign = |public: *const u8, secret: *const u8, message: *const u8, length: c_ulong| {
            let mut signature = [FILL; SR25519_SIGNATURE_SIZE as usize];
            without_panic(|| unsafe {
                sr25519_sign(signature.as_mut_ptr(), public, secret, message, length)
            });
            signature
        };
        let zero = [0u8; SR25519_SIGNATURE_SIZE as usize];
        let keypair = valid_keypair();
        let (secret, public) = keypair.split_at(SR25519_SECRET_SIZE as usize);
        let non_canonical = secret_with_key(ORDER);
        let message = b"invalid input";
        let length = message.len() as c_ulong;

        assert_eq!(sign(public.as_ptr(), non_canonical.as_ptr(), message.as_ptr(), length), zero);
        assert_eq!(sign(NON_POINT.as_ptr(), secret.as_ptr(), message.as_ptr(), length), zero);
        assert_eq!(sign(MALFORMED_PUBLIC.as_ptr(), secret.as_ptr(), message.as_ptr(), length), zero);
        assert_eq!(sign(ptr::null(), secret.as_ptr(), message.as_ptr(), length), zero);
        assert_eq!(sign(public.as_ptr(), ptr::null(), message.as_ptr(), length), zero);
        assert_eq!(sign(public.as_ptr(), secret.as_ptr(), ptr::null(), 1), zero);
        assert_eq!(sign(public.as_ptr(), secret.as_ptr(), message.as_ptr(),
                        u32::MAX as c_ulong + 1), zero);
        // Both keys parse, but the public key belongs to another secret.
        let other = mismatched_keypair();
        assert_eq!(sign(public.as_ptr(), other.as_ptr(), message.as_ptr(), length), zero);
        without_panic(|| unsafe {
            sr25519_sign(ptr::null_mut(), public.as_ptr(), secret.as_ptr(), message.as_ptr(), length)
        });

        // An empty message may come from a null pointer.
        let signature = sign(public.as_ptr(), secret.as_ptr(), ptr::null(), 0);
        assert!(unsafe { sr25519_verify(signature.as_ptr(), ptr::null(), 0, public.as_ptr()) });
    }

    #[test]
    fn from_ed25519_bytes_zeroes_output_for_an_invalid_secret() {
        let convert = |secret: *const u8| {
            let mut converted = [FILL; SR25519_SECRET_SIZE as usize];
            without_panic(|| unsafe { sr25519_from_ed25519_bytes(converted.as_mut_ptr(), secret) });
            converted
        };
        let zero = [0u8; SR25519_SECRET_SIZE as usize];
        // Divided by the cofactor, this key is still above l.
        let malformed = [0xffu8; SR25519_SECRET_SIZE as usize];
        assert_eq!(convert(malformed.as_ptr()), zero);
        assert_eq!(convert(ptr::null()), zero);
        without_panic(|| unsafe { sr25519_from_ed25519_bytes(ptr::null_mut(), malformed.as_ptr()) });

        let keypair = valid_keypair();
        let mut ed25519 = [0u8; SR25519_SECRET_SIZE as usize];
        unsafe { sr25519_to_ed25519_bytes(ed25519.as_mut_ptr(), keypair.as_ptr()) };
        assert_eq!(&convert(ed25519.as_ptr())[..], &keypair[..SR25519_SECRET_SIZE as usize]);
    }

    #[test]
    fn to_ed25519_bytes_zeroes_output_for_an_invalid_secret() {
        let convert = |secret: *const u8| {
            let mut converted = [FILL; SR25519_SECRET_SIZE as usize];
            without_panic(|| unsafe { sr25519_to_ed25519_bytes(converted.as_mut_ptr(), secret) });
            converted
        };
        let zero = [0u8; SR25519_SECRET_SIZE as usize];
        let non_canonical = secret_with_key(ORDER);
        let malformed = [0xffu8; SR25519_SECRET_SIZE as usize];
        assert_eq!(convert(non_canonical.as_ptr()), zero);
        assert_eq!(convert(malformed.as_ptr()), zero);
        assert_eq!(convert(ptr::null()), zero);
        without_panic(|| unsafe { sr25519_to_ed25519_bytes(ptr::null_mut(), non_canonical.as_ptr()) });
        assert_ne!(convert(valid_keypair().as_ptr()), zero);
    }

    const VRF_OUT_AND_PROOF_SIZE: usize = (SR25519_VRF_OUTPUT_SIZE + SR25519_VRF_PROOF_SIZE) as usize;

    fn vrf_sign(
        keypair: *const u8,
        message: *const u8,
        length: c_ulong,
        limit: *const u8,
    ) -> (Sr25519SignatureResult, bool, [u8; VRF_OUT_AND_PROOF_SIZE]) {
        let mut out_and_proof = [FILL; VRF_OUT_AND_PROOF_SIZE];
        let result = without_panic(|| unsafe {
            sr25519_vrf_sign_if_less(out_and_proof.as_mut_ptr(), keypair, message, length, limit)
        });
        (result.result, result.is_less, out_and_proof)
    }

    #[test]
    fn vrf_sign_if_less_refuses_an_invalid_keypair() {
        let zero = [0u8; VRF_OUT_AND_PROOF_SIZE];
        let message = b"vrf input";
        let length = message.len() as c_ulong;
        let limit = [0xffu8; SR25519_VRF_THRESHOLD_SIZE as usize];
        let valid = valid_keypair();
        let non_canonical = with_secret_key(ORDER);
        let non_point = with_public(NON_POINT);
        let mismatched = mismatched_keypair();

        assert_eq!(vrf_sign(non_canonical.as_ptr(), message.as_ptr(), length, limit.as_ptr()),
                   (Sr25519SignatureResult::ScalarFormatError, false, zero));
        assert_eq!(vrf_sign(mismatched.as_ptr(), message.as_ptr(), length, limit.as_ptr()),
                   (Sr25519SignatureResult::EquationFalse, false, zero));
        assert_eq!(vrf_sign(non_point.as_ptr(), message.as_ptr(), length, limit.as_ptr()),
                   (Sr25519SignatureResult::PointDecompressionError, false, zero));
        assert_eq!(vrf_sign(ptr::null(), message.as_ptr(), length, limit.as_ptr()),
                   (Sr25519SignatureResult::BytesLengthError, false, zero));
        assert_eq!(vrf_sign(valid.as_ptr(), ptr::null(), length, limit.as_ptr()),
                   (Sr25519SignatureResult::BytesLengthError, false, zero));
        assert_eq!(vrf_sign(valid.as_ptr(), message.as_ptr(), length, ptr::null()),
                   (Sr25519SignatureResult::BytesLengthError, false, zero));
        let result = without_panic(|| unsafe {
            sr25519_vrf_sign_if_less(ptr::null_mut(), valid.as_ptr(), message.as_ptr(), length, limit.as_ptr())
        });
        assert_eq!(result.result, Sr25519SignatureResult::BytesLengthError);

        let (result, is_less, out_and_proof) =
            vrf_sign(valid.as_ptr(), message.as_ptr(), length, limit.as_ptr());
        assert_eq!(result, Sr25519SignatureResult::Ok);
        assert!(is_less);
        assert_ne!(out_and_proof, zero);
    }

    #[test]
    fn vrf_verify_refuses_an_invalid_public_key() {
        let message = b"vrf input";
        let length = message.len() as c_ulong;
        let threshold = [0xffu8; SR25519_VRF_THRESHOLD_SIZE as usize];
        let keypair = valid_keypair();
        let public = &keypair[SR25519_SECRET_SIZE as usize..];
        let (result, _, out_and_proof) =
            vrf_sign(keypair.as_ptr(), message.as_ptr(), length, threshold.as_ptr());
        assert_eq!(result, Sr25519SignatureResult::Ok);
        let (output, proof) = out_and_proof.split_at(SR25519_VRF_OUTPUT_SIZE as usize);

        let verify = |public: *const u8, message: *const u8, output: *const u8,
                      proof: *const u8, threshold: *const u8| {
            let result = without_panic(|| unsafe {
                sr25519_vrf_verify(public, message, length, output, proof, threshold)
            });
            (result.result, result.is_less)
        };
        let (m, o, p, t) = (message.as_ptr(), output.as_ptr(), proof.as_ptr(), threshold.as_ptr());
        let refused = |result| (result, false);
        assert_eq!(verify(NON_POINT.as_ptr(), m, o, p, t), refused(Sr25519SignatureResult::PointDecompressionError));
        assert_eq!(verify(MALFORMED_PUBLIC.as_ptr(), m, o, p, t), refused(Sr25519SignatureResult::PointDecompressionError));
        assert_eq!(verify(ptr::null(), m, o, p, t), refused(Sr25519SignatureResult::BytesLengthError));
        assert_eq!(verify(public.as_ptr(), ptr::null(), o, p, t), refused(Sr25519SignatureResult::BytesLengthError));
        assert_eq!(verify(public.as_ptr(), m, ptr::null(), p, t), refused(Sr25519SignatureResult::BytesLengthError));
        assert_eq!(verify(public.as_ptr(), m, o, ptr::null(), t), refused(Sr25519SignatureResult::BytesLengthError));
        assert_eq!(verify(public.as_ptr(), m, o, p, ptr::null()), refused(Sr25519SignatureResult::BytesLengthError));
        assert_eq!(verify(public.as_ptr(), m, o, p, t), (Sr25519SignatureResult::Ok, true));
    }

    #[test]
    fn checked_sign_refuses_a_message_too_long_for_the_transcript() {
        // The length is refused before the message is read, so a short buffer is enough.
        let keypair = valid_keypair();
        let (secret, public) = keypair.split_at(SR25519_SECRET_SIZE as usize);
        let message = [0u8; 1];
        let mut signature = [FILL; SR25519_SIGNATURE_SIZE as usize];
        let result = without_panic(|| unsafe {
            sr25519_sign_checked(
                signature.as_mut_ptr(), signature.len(),
                public.as_ptr(), public.len(),
                secret.as_ptr(), secret.len(),
                message.as_ptr(), u32::MAX as usize + 1,
            )
        });
        assert_eq!(result, Sr25519SignResult::Sr25519SignInvalidArgument);
        assert_eq!(signature, [0u8; SR25519_SIGNATURE_SIZE as usize]);
    }
}
