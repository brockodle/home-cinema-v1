/// User-selectable Movies browse page sizes (Flat grid).
enum MovieBrowsePageSize {
  n25(25, '25'),
  n50(50, '50'),
  n75(75, '75'),
  all(0, 'All');

  const MovieBrowsePageSize(this.apiLimit, this.label);

  /// Value sent as `limit` on `/api/library/browse` (`0` = all rows).
  final int apiLimit;
  final String label;

  bool get showsAll => this == MovieBrowsePageSize.all;

  static MovieBrowsePageSize? fromStoredValue(int? value) {
    if (value == null) return null;
    for (final choice in MovieBrowsePageSize.values) {
      if (choice.apiLimit == value) return choice;
    }
    return null;
  }

  static MovieBrowsePageSize defaultChoice = MovieBrowsePageSize.n50;
}
