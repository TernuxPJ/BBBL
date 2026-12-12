import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../core/theme/bbbl_theme.dart';

/// Crisp offline local SVG icon renderer using `assets/icons/<name>.svg`.
class BbblIcon extends StatelessWidget {
  const BbblIcon(
    this.name, {
    super.key,
    this.size = 18,
    this.color = BbblColors.textSecondary,
  });

  final String name;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.asset(
      'assets/icons/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}
