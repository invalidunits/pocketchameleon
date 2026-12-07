import 'package:flutter_test/flutter_test.dart';
import 'package:pocketchameleon/models/wallet_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const storage = WalletStorage();

  test('empty storage gives an empty wallet', () async {
    SharedPreferences.setMockInitialValues({});
    final wallet = await storage.load();
    expect(wallet.jimmies, 0);
    expect(wallet.ownedNameColors, isEmpty);
    expect(wallet.selectedNameColor, 'Default');
    expect(wallet.lastDailyRewardClaim, isNull);
  });

  test('save then load round-trips', () async {
    SharedPreferences.setMockInitialValues({});
    final claim = DateTime(2026, 12, 6, 9, 30);
    await storage.save(
      Wallet(
        jimmies: 275,
        ownedNameColors: {'Red', 'Purple'},
        selectedNameColor: 'Purple',
        lastDailyRewardClaim: claim,
      ),
    );
    final wallet = await storage.load();
    expect(wallet.jimmies, 275);
    expect(wallet.ownedNameColors, {'Red', 'Purple'});
    expect(wallet.selectedNameColor, 'Purple');
    expect(wallet.lastDailyRewardClaim, claim);
  });

  test('invalid saved values are dropped', () async {
    SharedPreferences.setMockInitialValues({
      'wallet.jimmies': -50,
      'wallet.ownedNameColors': ['Red', 'Rainbow'],
      'wallet.selectedNameColor': 'Blue', // not owned
    });
    final wallet = await storage.load();
    expect(wallet.jimmies, 0);
    expect(wallet.ownedNameColors, {'Red'});
    expect(wallet.selectedNameColor, 'Default');
  });

  test('clearing the daily claim removes it', () async {
    SharedPreferences.setMockInitialValues({});
    await storage.save(Wallet(lastDailyRewardClaim: DateTime(2026)));
    await storage.save(const Wallet());
    expect((await storage.load()).lastDailyRewardClaim, isNull);
  });
}
