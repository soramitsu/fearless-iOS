import UIKit
import CoreData
import Security
import IrohaCrypto
import SSFModels

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Writer", sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        window = UIWindow(windowScene: scene as! UIWindowScene)
        window!.rootViewController = UIViewController()
        window!.makeKeyAndVisible()
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        // Only fresh owned simulators; refusal makes a rerun unable to replace evidence.
        guard !FileManager.default.fileExists(atPath: documents.appendingPathComponent("historical-state.json").path) else { return }
        do {
            try writeHistoricalState(documents: documents)
        } catch {
            try! String(describing: error).write(to: documents.appendingPathComponent("writer-error.txt"), atomically: true, encoding: .utf8)
        }
    }
}
func writeHistoricalState(documents: URL) throws {
    let inputs = try JSONSerialization.jsonObject(with: Data(contentsOf: Bundle.main.url(forResource: "inputs", withExtension: "json")!)) as! [String: Any]
    let fixtures = inputs["wallets"] as! [[String: Any]]
    let keychain = Keychain()
    let factory = HistoricalAccountFactory(keystore: keychain)
    let model = NSManagedObjectModel(contentsOf: Bundle.main.url(forResource: "Historical", withExtension: "mom")!)!
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    let folder = documents.appendingPathComponent("CoreData")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil,
        at: folder.appendingPathComponent("UserDataModel.sqlite"), options: [NSSQLitePragmasOption: ["journal_mode": "DELETE"]])
    let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
    context.persistentStoreCoordinator = coordinator
    let mapper = ManagedMetaAccountMapper()
    var observations: [[String: Any]] = []
    var tags = [KeystoreTagV2.pincode.rawValue]
    for (index, fixture) in fixtures.enumerated() {
        let secret = fixture["secret"] as! [String: Any]
        let mnemonicText = secret["mnemonic"] as? String
        let substratePath = fixture["substrateDerivationPath"] as? String ?? ""
        let ethereumPath = fixture["ethereumDerivationPath"] as? String
        let crypto = CryptoType(rawValue: fixture["cryptoType"] as? String ?? "sr25519")!
        let operation: BaseOperation<MetaAccountModel>
        if fixture["importKind"] as? String == "json" {
            let request = MetaAccountImportKeystoreRequest(substrateKeystore: secret["keystoreJson"] as! String,
                ethereumKeystore: nil, substratePassword: secret["password"] as! String,
                ethereumPassword: nil, username: "Historical " + (fixture["id"] as! String), cryptoType: crypto)
            operation = factory.newMetaAccountOperation(request: request, isBackedUp: false)
        } else if fixture["importKind"] as? String == "seed" {
            let request = MetaAccountImportSeedRequest(substrateSeed: secret["seedHex"] as! String,
                ethereumSeed: secret["ethereumPrivateKeyHex"] as? String,
                username: "Historical " + (fixture["id"] as! String), substrateDerivationPath: substratePath,
                ethereumDerivationPath: ethereumPath, cryptoType: crypto)
            operation = factory.newMetaAccountOperation(request: request, isBackedUp: false)
        } else {
            let mnemonic = try IRMnemonicCreator().mnemonic(fromList: mnemonicText!)
            let request = MetaAccountImportMnemonicRequest(mnemonic: mnemonic, username: "Historical " + (fixture["id"] as! String),
                substrateDerivationPath: substratePath, ethereumDerivationPath: ethereumPath!, cryptoType: crypto, defaultChainId: nil)
            operation = factory.newMetaAccountOperation(request: request, isBackedUp: false)
        }
        operation.start()
        let wallet = try operation.result!.get()
        let managed = ManagedMetaAccountModel(info: wallet, isSelected: index == fixtures.count - 1)
        let entity = CDMetaAccount(context: context)
        try mapper.populate(entity: entity, from: managed, using: context)
        // Each historical save commits before next insertion, as in the app repository.
        try context.save()
        let roundtrip = try mapper.transform(entity: entity)
        precondition(roundtrip.info == wallet)
        tags.append(KeystoreTagV2.substrateSecretKeyTagForMetaId(wallet.metaId))
        if fixture["importKind"] as? String != "json" { tags.append(KeystoreTagV2.substrateSeedTagForMetaId(wallet.metaId)) }
        if mnemonicText != nil { tags.append(KeystoreTagV2.entropyTagForMetaId(wallet.metaId)) }
        if wallet.ecosystem.ethereumPublicKey != nil {
            tags += [KeystoreTagV2.ethereumSecretKeyTagForMetaId(wallet.metaId), KeystoreTagV2.ethereumSeedTagForMetaId(wallet.metaId)]
            if let path = ethereumPath, !path.isEmpty { tags.append(KeystoreTagV2.ethereumDerivationTagForMetaId(wallet.metaId)) }
        }
        if !substratePath.isEmpty { tags.append(KeystoreTagV2.substrateDerivationTagForMetaId(wallet.metaId)) }
        var addresses: [String: String] = [:]
        for prefix in [UInt16(0), 2, 42] {
            addresses[String(prefix)] = try SS58AddressFactory().address(fromAccountId: wallet.ecosystem.substrateAccountId!, type: prefix)
        }
        var observation: [String: Any] = ["fixture": fixture["id"]!, "metaId": wallet.metaId, "name": wallet.name,
            "order": roundtrip.order, "isSelected": roundtrip.isSelected,
            "cryptoType": crypto.rawValue, "substrateDerivationPath": substratePath, "substrateAddresses": addresses,
            "substratePublicKey": wallet.ecosystem.substratePublicKey!.toHex(),
            "substrateAccountId": wallet.ecosystem.substrateAccountId!.toHex()]
        if let value = wallet.ecosystem.ethereumPublicKey { observation["ethereumPublicKey"] = value.toHex() }
        if let value = wallet.ecosystem.ethereumAddress { observation["ethereumAddress"] = value.toHex() }
        if let value = ethereumPath { observation["ethereumDerivationPath"] = value }
        if let value = mnemonicText { observation["mnemonic"] = value }
        observations.append(observation)
    }
    var negativeImports: [[String: Any]] = []
    if inputs["profile"] as? String == "json-only-v1" {
        let secret = fixtures[0]["secret"] as! [String: Any]
        let password = secret["password"] as! String
        let v3 = (inputs["negative"] as! [String: Any])["ethereumV3"] as! String
        for (name, attemptPassword, ethereumJson) in [("wrong-password", password + "-wrong", nil as String?),
                ("NFD-password", password.decomposedStringWithCanonicalMapping, nil), ("ethereum-v3", password, v3)] {
            let before = try historicalSecrets()
            let request = MetaAccountImportKeystoreRequest(substrateKeystore: secret["keystoreJson"] as! String,
                ethereumKeystore: ethereumJson, substratePassword: attemptPassword,
                ethereumPassword: password, username: "Rejected fixture", cryptoType: .sr25519)
            let operation = factory.newMetaAccountOperation(request: request, isBackedUp: false)
            operation.start()
            guard case let .failure(error) = operation.result! else { fatalError("Historical negative import accepted") }
            let after = try historicalSecrets()
            precondition(after == before, "Rejected historical import mutated Keychain")
            negativeImports.append(["probe": name, "rejected": true, "keysUnchanged": true, "error": String(describing: error)])
        }
    }
    try coordinator.remove(store)
    SettingsManager.shared.biometryEnabled = true
    let publicPin = inputs["publicPin"] as! String
    // Same dependency, identifier and UTF8 representation as the old PIN writer.
    KeychainManager.shared.saveSecret(publicPin, for: KeystoreTagV2.pincode.rawValue, completionQueue: .main) { success in
        do {
            precondition(success, "Historical PIN acknowledgement failed")
            var entries: [[String: Any]] = []
            for tag in tags {
                let bytes = try keychain.fetchKey(for: tag)
                let query: [String: Any] = [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: Data(tag.utf8), kSecReturnAttributes as String: true]
                var result: CFTypeRef?
                let status = SecItemCopyMatching(query as CFDictionary, &result)
                precondition(status == errSecSuccess)
                let attributes = result as! [String: Any]
                precondition(attributes[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
                entries.append(["tag": tag, "hex": bytes.toHex(), "accessible": attributes[kSecAttrAccessible as String]!, "accessGroup": attributes[kSecAttrAccessGroup as String] ?? ""])
            }
            let result: [String: Any] = ["profile": inputs["profile"] ?? "mnemonic-roots-v1", "release": "4.0.4", "appRevision": "195b0230743fa3c5fb74fbf05f4e4ee38b2d0bcf", "wallets": observations, "keychain": entries, "negativeImports": negativeImports, "publicPin": publicPin, "biometryEnabled": SettingsManager.shared.biometryEnabled!, "bundleId": Bundle.main.bundleIdentifier!]
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: documents.appendingPathComponent("historical-state.json"), options: .atomic)
        } catch {
            try! String(describing: error).write(to: documents.appendingPathComponent("writer-error.txt"), atomically: true, encoding: .utf8)
        }
    }
}

// Whole application-accessible SecItem key inventory, not only the expected fixture tags.
func historicalSecrets() throws -> [String: String] {
    let query: [String: Any] = [kSecClass as String: kSecClassKey, kSecReturnAttributes as String: true,
        kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitAll]
    var result: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &result)
    if status == errSecItemNotFound { return [:] }
    guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    var inventory: [String: String] = [:]
    for record in result as! [[String: Any]] {
        let tag = (record[kSecAttrApplicationTag as String] as! Data).base64EncodedString()
        precondition(inventory[tag] == nil)
        inventory[tag] = (record[kSecValueData as String] as! Data).base64EncodedString()
    }
    return inventory
}
