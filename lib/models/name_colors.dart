import 'package:flutter/material.dart';

/// Username colours sold in the shop. The server relays a player's choice to
/// everyone in the match, so keep the names in sync with
/// `Match.AllowedNameColors` in the server.
class NameColors {
  NameColors._();

  /// The free colour: the normal text colour for wherever the name is shown.
  static const String defaultColor = 'Default';

  /// Colours that can be bought, by name.
  static const Map<String, Color> palette = {
    'Red': Colors.red,
    'Blue': Colors.blue,
    'Yellow': Colors.yellow,
    'Orange': Colors.orange,
    'Green': Colors.green,
    'Purple': Colors.purple,
  };

  /// The colour to draw a name in, or null for the surrounding text colour.
  static Color? of(String? color) => palette[color];
}
