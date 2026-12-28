/// Pairs rows with columns, each at most once, so that the sum of [gain] over
/// the pairs is the largest (the Hungarian method). Answers the pairs with a
/// gain over 0 as `(row, column)`.
List<(int, int)> assign(List<List<double>> gain) {
  if (gain.isEmpty || gain.first.isEmpty) return const <(int, int)>[];

  // The method needs no more rows than columns.
  final bool isTurned = gain.length > gain.first.length;
  final int rows = isTurned ? gain.first.length : gain.length;
  final int columns = isTurned ? gain.length : gain.first.length;
  double cost(int row, int column) =>
      isTurned ? -gain[column][row] : -gain[row][column];

  // 1. Potentials of rows and columns; index 0 stands for "none".
  final List<double> ofRow = List<double>.filled(rows + 1, 0);
  final List<double> ofColumn = List<double>.filled(columns + 1, 0);
  final List<int> rowOf = List<int>.filled(columns + 1, 0);
  final List<int> way = List<int>.filled(columns + 1, 0);

  // 2. One row more in each round, along the cheapest path to a free column.
  for (int row = 1; row <= rows; row++) {
    rowOf[0] = row;
    int column = 0;
    final List<double> least = List<double>.filled(
      columns + 1,
      double.infinity,
    );
    final List<bool> isUsed = List<bool>.filled(columns + 1, false);
    while (rowOf[column] != 0) {
      isUsed[column] = true;
      final int from = rowOf[column];
      double step = double.infinity;
      int next = 0;
      for (int to = 1; to <= columns; to++) {
        if (isUsed[to]) continue;
        final double reduced =
            cost(from - 1, to - 1) - ofRow[from] - ofColumn[to];
        if (reduced < least[to]) {
          least[to] = reduced;
          way[to] = column;
        }
        if (least[to] < step) {
          step = least[to];
          next = to;
        }
      }
      for (int to = 0; to <= columns; to++) {
        if (isUsed[to]) {
          ofRow[rowOf[to]] += step;
          ofColumn[to] -= step;
        } else {
          least[to] -= step;
        }
      }
      column = next;
    }
    while (column != 0) {
      rowOf[column] = rowOf[way[column]];
      column = way[column];
    }
  }

  return <(int, int)>[
    for (int column = 1; column <= columns; column++)
      if (rowOf[column] != 0 && cost(rowOf[column] - 1, column - 1) < 0)
        isTurned
            ? (column - 1, rowOf[column] - 1)
            : (rowOf[column] - 1, column - 1),
  ];
}
