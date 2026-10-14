import copy
import unittest
from profiles import BASE, CURVES, VARIANTS, make_wallets, require_snapshot

class ProfileInventoryTests(unittest.TestCase):
    def catalog(self):
        return dict(wallets=[dict(id=name, secret=dict(mnemonic='public fixture '+name,
            substratePath='//polkadot//0///p@ss', ethereumPath="m/44'/60'/0'/0/1",
            substratePaths=['//polkadot/0','/0'])) for name in ['GW-M1','GW-M2','GW-M4','GW-M5']])

    def test_writer_inventory_copies_exact_public_catalog_and_all_mandatory_soft_paths(self):
        catalog=self.catalog();saved=copy.deepcopy(catalog)
        wallets=make_wallets(catalog,CURVES)
        self.assertEqual(len(wallets),7)
        self.assertEqual([w['substrateDerivationPath'] for w in wallets[-2:]],['//polkadot/0','/0'])
        self.assertEqual([w['cryptoType'] for w in wallets[2:5]],['sr25519','ed25519','ecdsa'])
        self.assertEqual([w['id'] for w in make_wallets(catalog,BASE)],['GW-M1','GW-M2'])
        wallets[0]['secret']['mnemonic']='changed'
        self.assertEqual(catalog,saved)

    def test_unknown_profile_or_drifted_catalog_cannot_generate_a_replacement_fixture(self):
        with self.assertRaises(KeyError):make_wallets(self.catalog(),'unknown')
        for field,value in [('substratePath','//other'),('ethereumPath',"m/44'/60'/0'/0/0"),('substratePaths',[])]:
            catalog=self.catalog()
            index=3 if field=='substratePaths' else 2
            catalog['wallets'][index]['secret'][field]=value
            with self.subTest(field=field),self.assertRaises(ValueError):make_wallets(catalog,CURVES)

    def test_reader_gate_rejects_missing_duplicate_or_wrong_curve_path_and_golden_identity(self):
        golden=dict(values={});wallets=[]
        for i,(name,_,curve,path,eth,key,addr) in enumerate(VARIANTS[CURVES]):
            if key:golden['values'][key]='aa'
            golden['values'][addr]='bb'
            wallets.append(dict(fixture=name,cryptoType={'sr25519':0,'ed25519':1,'ecdsa':2}[curve],substrateDerivationPath=path,
                ethereumDerivationPath=eth,substratePublicKey='aa',ethereumAddress='bb',substrateAddresses={'0':'address0','42':'address42'}))
        golden['values']['GW-M5/sr25519/hard-soft/ss58-0']='address0'
        golden['values']['GW-M5/sr25519/soft/ss58-42']='address42'
        valid=dict(profile=CURVES,wallets=wallets,keychain=[dict(tag=str(i)) for i in range(48)])
        require_snapshot(valid,CURVES,golden)
        invalid=[]
        wrong=copy.deepcopy(valid);wrong['wallets'].pop();invalid.append(wrong)
        wrong=copy.deepcopy(valid);wrong['keychain'][1]=wrong['keychain'][0];invalid.append(wrong)
        for field,value in [('cryptoType',1),('substrateDerivationPath','/other'),('ethereumDerivationPath','/other'),('substratePublicKey','cc'),('ethereumAddress','cc')]:
            wrong=copy.deepcopy(valid);wrong['wallets'][0][field]=value;invalid.append(wrong)
        wrong=copy.deepcopy(valid);wrong['wallets'][-1]['substrateAddresses']['42']='other';invalid.append(wrong)
        for state in invalid:
            with self.subTest(state=state),self.assertRaises(ValueError):require_snapshot(state,CURVES,golden)

if __name__=='__main__':unittest.main()
