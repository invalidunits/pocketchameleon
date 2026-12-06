class Constants {
  static const int maxPlayers = 4;
  static const int serverCodeLength = 6;
  static const int maxServerNameLength = 24;
  static const int maxPlayerNameLength = 24;

  /// Match join codes, e.g. "K7M2QX". Keep in sync with MatchCode.cs on the server.
  static const int matchCodeLength = 6;

  /// Characters a match code can contain (no look-alikes such as 0/O or 1/I/L).
  static const String matchCodeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  /// Upper-cases a typed code and drops spaces and dashes.
  static String normalizeMatchCode(String input) =>
      input.toUpperCase().replaceAll(RegExp(r'[\s-]'), '');
  static const int randomNameNumberMin = 10;
  static const int randomNameNumberMax = 99;

  static const String codeCharacters = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static const List<String> nameAdjectives = [
    'Sneaky',
    'Clever',
    'Hidden',
    'Silent',
    'Swift',
    'Slippery',
    'Curious',
    'Lucky',
    'Sleepy',
    'Mysterious',
    'Stealthy',
    'Invisible',
    'Visible',
    'Obvious',
  ];

  static const List<String> nameNouns = [
    'Chameleon',
    'Gecko',
    'Rat',
    'Ox',
    'Tiger',
    'Rabbit',
    'Dragon',
    'Snake',
    'Horse',
    'Goat',
    'Monkey',
    'Rooster',
    'Dog',
    'Pig',
  ];
}
