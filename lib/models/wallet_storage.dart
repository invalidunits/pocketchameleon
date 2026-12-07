import 'package:shared_preferences/shared_preferences.dart';

import 'name_colors.dart';

/// What the shop keeps on this device between launches.
class Wallet {
  final int jimmies;
  final Set<String> ownedNameColors;
  final String selectedNameColor;
  final DateTime? lastDailyRewardClaim;

  const Wallet({
    this.jimmies = 0,
    this.ownedNameColors = const {},
    this.selectedNameColor = NameColors.defaultColor,
    this.lastDailyRewardClaim,
  });
}

/// Saves the [Wallet] in local storage (SharedPreferences: NSUserDefaults on
/// iOS, a preferences file on Android). It's per device, not per account.
class WalletStorage {
  static const _jimmiesKey = 'wallet.jimmies';
  static const _ownedColorsKey = 'wallet.ownedNameColors';
  static const _selectedColorKey = 'wallet.selectedNameColor';
  static const _dailyClaimKey = 'wallet.lastDailyRewardClaim';

  const WalletStorage();

  /// Reads the saved wallet, dropping anything that isn't valid (unknown
  /// colours, a negative balance, a selected colour that isn't owned).
  Future<Wallet> load() async {
    final prefs = await SharedPreferences.getInstance();

    final jimmies = prefs.getInt(_jimmiesKey) ?? 0;
    final owned = (prefs.getStringList(_ownedColorsKey) ?? const [])
        .where(NameColors.palette.containsKey)
        .toSet();
    var selected = prefs.getString(_selectedColorKey);
    if (selected == null || !owned.contains(selected)) {
      selected = NameColors.defaultColor;
    }
    final claimMs = prefs.getInt(_dailyClaimKey);

    return Wallet(
      jimmies: jimmies < 0 ? 0 : jimmies,
      ownedNameColors: owned,
      selectedNameColor: selected,
      lastDailyRewardClaim: claimMs == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(claimMs, isUtc: true).toLocal(),
    );
  }

  Future<void> save(Wallet wallet) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_jimmiesKey, wallet.jimmies);
    await prefs.setStringList(
      _ownedColorsKey,
      wallet.ownedNameColors.toList()..sort(),
    );
    await prefs.setString(_selectedColorKey, wallet.selectedNameColor);
    final claim = wallet.lastDailyRewardClaim;
    if (claim == null) {
      await prefs.remove(_dailyClaimKey);
    } else {
      await prefs.setInt(_dailyClaimKey, claim.millisecondsSinceEpoch);
    }
  }
}
