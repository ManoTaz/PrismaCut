import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Ícone oficial da marca Prisma Cut recortado em squircle com fundo transparente.
class PrismaCutLogo extends StatelessWidget {
  const PrismaCutLogo({
    super.key,
    this.size = 44.0,
    this.borderRadius = 10.0,
  });

  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: Transform.scale(
          // Ajusta a margem transparente externa ao redor do squircle
          scale: 1.56,
          child: Image.asset(
            'assets/prisma_cut_logo.png',
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Icon(
              Icons.change_history,
              size: size * 0.56,
              color: EditorTheme.accent,
            ),
          ),
        ),
      ),
    );
  }
}
