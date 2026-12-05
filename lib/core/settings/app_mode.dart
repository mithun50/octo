/// What the app is for: the mode island at the top of the shell switches it.
///
/// [music] shows only the music tabs, [movies] only the Watch tabs, [everything] both.
enum AppMode {
  music,
  movies,
  everything;

  /// The mode saved as [name], or [everything] for anything unknown.
  static AppMode parse(String? name) {
    for (final m in values) {
      if (m.name == name) return m;
    }
    return everything;
  }
}
