/// What the Full Cover card on Now Playing casts behind itself (#1380).
enum NowPlayingCardEffect {
  shadow('shadow'),
  glow('glow');

  new(this.storageKey);

  /// Value persisted in `app_settings.now_playing_card_effect`.
  final String storageKey;

  /// Resolves a stored value, falling back to [shadow] for unknown values.
  static NowPlayingCardEffect parse(String? value) {
    for (final option in values) {
      if (option.storageKey == value) return option;
    }
    return shadow;
  }
}
