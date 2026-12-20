#import <Foundation/Foundation.h>
#import <sr25519lib/sr25519.h>

#import "SNKeyFactory.h"
#import "SNKeypair.h"
#import "SNSigner.h"
#import "SNSignatureVerifier.h"

/// Carries bytes that SNPrivateKey refuses, to reach the checks behind it.
@interface UncheckedPrivateKey : SNPrivateKey
@property(copy, nonatomic) NSData *uncheckedData;
@end

@implementation UncheckedPrivateKey
- (nonnull NSData*)rawData {
    return self.uncheckedData;
}
@end

int main(void) {
    @autoreleasepool {
        uint8_t seedBytes[32];
        for (size_t index = 0; index < sizeof(seedBytes); index++) seedBytes[index] = (uint8_t)index;
        NSData *seed = [NSData dataWithBytes:seedBytes length:sizeof(seedBytes)];
        NSError *error = nil;
        id<SNKeypairProtocol> keypair = [[SNKeyFactory new] createKeypairFromSeed:seed error:&error];
        if (!keypair || error) return 1;

        NSData *message = [@"SR25519 signer boundary" dataUsingEncoding:NSUTF8StringEncoding];
        SNSigner *signer = [[SNSigner alloc] initWithKeypair:keypair];
        SNSignature *signature = [signer sign:message error:&error];
        if (!signature || error ||
            ![[SNSignatureVerifier new] verify:signature
                                 forOriginalData:message
                                  usingPublicKey:keypair.publicKey]) return 2;

        NSData *badSecretBytes = [NSData dataWithBytes:(uint8_t[64]){[0 ... 63] = 0xff} length:64];
        if ([[SNPrivateKey alloc] initWithRawData:badSecretBytes error:&error] ||
            ![error.domain isEqualToString:@"SNPrivateKey"] ||
            error.code != IRCryptoKeyErrorInvalidRawData) return 3;
        error = nil;
        if ([[SNPrivateKey alloc] initWithFromEd25519:badSecretBytes error:&error] ||
            ![error.domain isEqualToString:@"SNPrivateKey"] ||
            error.code != IRCryptoKeyErrorInvalidRawData) return 7;
        error = nil;
        SNPrivateKey *converted = [[SNPrivateKey alloc] initWithFromEd25519:[keypair.privateKey toEd25519Data]
                                                                      error:&error];
        if (!converted || error || ![converted.rawData isEqualToData:keypair.privateKey.rawData]) return 8;

        UncheckedPrivateKey *badSecret = [[UncheckedPrivateKey alloc] initWithRawData:keypair.privateKey.rawData
                                                                                error:&error];
        if (!badSecret || error) return 9;
        badSecret.uncheckedData = badSecretBytes;
        SNSigner *badSecretSigner = [[SNSigner alloc] initWithKeypair:
            [[SNKeypair alloc] initWithPrivateKey:badSecret publicKey:keypair.publicKey]];
        if ([badSecretSigner sign:message error:&error] ||
            ![error.domain isEqualToString:@"SNSigner"] ||
            error.code != Sr25519SignInvalidSecret) return 4;

        error = nil;
        NSData *badPublicBytes = [NSData dataWithBytes:(uint8_t[32]){[0 ... 31] = 0xff} length:32];
        SNPublicKey *badPublic = [[SNPublicKey alloc] initWithRawData:badPublicBytes error:&error];
        if (!badPublic || error) return 5;
        SNSigner *badPublicSigner = [[SNSigner alloc] initWithKeypair:
            [[SNKeypair alloc] initWithPrivateKey:keypair.privateKey publicKey:badPublic]];
        if ([badPublicSigner sign:message error:&error] ||
            ![error.domain isEqualToString:@"SNSigner"] ||
            error.code != Sr25519SignInvalidPublic) return 6;

        SNKeyFactory *factory = [SNKeyFactory new];
        NSData *chaincode = [NSMutableData dataWithLength:SR25519_CHAINCODE_SIZE];
        SNKeypair *badPublicParent = [[SNKeypair alloc] initWithPrivateKey:keypair.privateKey publicKey:badPublic];
        SNKeypair *badSecretParent = [[SNKeypair alloc] initWithPrivateKey:badSecret publicKey:keypair.publicKey];
        for (SNKeypair *parent in @[badPublicParent, badSecretParent]) {
            error = nil;
            if ([factory createKeypairHard:parent chaincode:chaincode error:&error] ||
                ![error.domain isEqualToString:@"SNKeyFactory"] ||
                error.code != SNKeyFactoryErrorInvalidKeypair) return 10;
            error = nil;
            if ([factory createKeypairSoft:parent chaincode:chaincode error:&error] ||
                ![error.domain isEqualToString:@"SNKeyFactory"] ||
                error.code != SNKeyFactoryErrorInvalidKeypair) return 11;
        }
        error = nil;
        if ([factory createPublicKeySoft:badPublic chaincode:chaincode error:&error] ||
            ![error.domain isEqualToString:@"SNKeyFactory"] ||
            error.code != SNKeyFactoryErrorInvalidPublicKey) return 12;
        error = nil;
        SNPublicKey *childPublic = [factory createPublicKeySoft:keypair.publicKey chaincode:chaincode error:&error];
        id<SNKeypairProtocol> child = [factory createKeypairSoft:keypair chaincode:chaincode error:&error];
        if (!childPublic || !child || error || ![childPublic.rawData isEqualToData:child.publicKey.rawData]) return 13;

        puts("ObjC signer: valid signature verified; malformed secret/public returned errors");
        puts("ObjC keys: malformed secrets, Ed25519 secrets and derivation parents returned errors");
        return 0;
    }
}
