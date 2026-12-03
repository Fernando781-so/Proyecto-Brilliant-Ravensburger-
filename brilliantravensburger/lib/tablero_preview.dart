import 'package:flutter/material.dart';

import 'brilliantravensburger.dart';

/// Marco y fondo visual de tablero físico (adaptado a tema claro y oscuro)
/// para que las casillas 7x7 resalten sobre el fondo general de la app.
class BoardFrame extends StatelessWidget {
  const BoardFrame({
    super.key,
    required this.child,
    this.compact = false,
  });

  final Widget child;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final esOscuro = Theme.of(context).brightness == Brightness.dark;
    final outerRadius = compact ? 8.0 : 18.0;
    final innerRadius = compact ? 5.0 : 12.0;
    final outerPadding = compact ? 3.0 : 8.0;
    final innerPadding = compact ? 2.0 : 6.0;

    return Container(
      padding: EdgeInsets.all(outerPadding),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: esOscuro
              ? const [Color(0xFF2B3445), Color(0xFF1A202C)]
              : const [Color(0xFF3E4C63), Color(0xFF283345)],
        ),
        borderRadius: BorderRadius.circular(outerRadius),
        border: Border.all(
          color: esOscuro
              ? const Color(0xFF5A6B88)
              : const Color(0xFF52637E),
          width: compact ? 1.2 : 2.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: esOscuro ? 0.45 : 0.28),
            blurRadius: compact ? 4 : 14,
            offset: Offset(0, compact ? 2 : 6),
          ),
        ],
      ),
      child: Container(
        padding: EdgeInsets.all(innerPadding),
        decoration: BoxDecoration(
          color: esOscuro ? const Color(0xFF131820) : const Color(0xFFF3EFE6),
          borderRadius: BorderRadius.circular(innerRadius),
          border: Border.all(
            color: esOscuro
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.14),
            width: 1,
          ),
        ),
        child: child,
      ),
    );
  }
}

class TableroPreview extends StatelessWidget {
  const TableroPreview({
    super.key,
    required this.boardId,
    this.size = 64,
    this.highlightedZoneIndex,
    this.showStartingPositions = true,
  });

  final int boardId;
  final double size;
  final int? highlightedZoneIndex;
  final bool showStartingPositions;

  Color _colorForRegion(Region region) {
    switch (region) {
      case Region.amarillo:
        return Colors.amber.shade200;
      case Region.verde:
        return Colors.green.shade200;
      case Region.azul:
        return Colors.blue.shade200;
      case Region.lila:
        return Colors.purple.shade200;
      case Region.rojo:
        return Colors.red.shade200;
      case Region.blanco:
        return Colors.white;
      case Region.naranja:
        return Colors.orange.shade200;
    }
  }

  @override
  Widget build(BuildContext context) {
    final board = crearTablero(boardId);
    final startingPositions = obtenerPosicionesInicialesTablero(boardId);

    return SizedBox(
      width: size,
      height: size,
      child: BoardFrame(
        compact: true,
        child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 7,
          crossAxisSpacing: 1.5,
          mainAxisSpacing: 1.5,
        ),
        itemCount: 49,
        itemBuilder: (context, index) {
          final row = index ~/ 7;
          final column = index % 7;
          final zoneIndex = board.zonas.indexWhere(
            (zone) => zone.posiciones.any(
              (position) => position[0] == row && position[1] == column,
            ),
          );
          final region = zoneIndex >= 0
              ? board.zonas[zoneIndex].region
              : Region.verde;
          final isStartingPosition =
              showStartingPositions &&
              startingPositions.any(
                (position) => position[0] == row && position[1] == column,
              );
          final hasHighlight = highlightedZoneIndex != null;
          final isHighlighted = hasHighlight && zoneIndex == highlightedZoneIndex;
          final baseColor = _colorForRegion(region);

          return DecoratedBox(
            decoration: BoxDecoration(
              color: hasHighlight && !isHighlighted
                  ? baseColor.withValues(alpha: 0.3)
                  : baseColor,
              border: Border.all(
                color: isHighlighted
                    ? Colors.deepPurple
                    : isStartingPosition
                    ? Colors.black87
                    : Colors.black26,
                width: isHighlighted
                    ? 2.2
                    : isStartingPosition
                    ? 1.5
                    : 0.5,
              ),
              borderRadius: BorderRadius.circular(2),
            ),
          );
        },
        ),
      ),
    );
  }
}
