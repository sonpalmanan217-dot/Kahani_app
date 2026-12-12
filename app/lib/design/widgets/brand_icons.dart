import 'package:flutter/widgets.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

/// Apps people share to. Logos come from Font Awesome's brand set.
enum ShareBrand { whatsapp, instagram, facebook, telegram }

/// Official-looking colours for each app.
abstract final class BrandColors {
  static const whatsapp = Color(0xFF25D366);
  static const facebook = Color(0xFF1877F2);
  static const telegram = Color(0xFF229ED9);

  /// Instagram's warm-to-purple logo gradient.
  static const instagram = LinearGradient(
    begin: Alignment.bottomLeft,
    end: Alignment.topRight,
    colors: [Color(0xFFFEDA75), Color(0xFFFA7E1E), Color(0xFFD62976), Color(0xFF962FBF), Color(0xFF4F5BD5)],
    stops: [0, 0.25, 0.5, 0.75, 1],
  );
}

FaIconData _logo(ShareBrand b) => switch (b) {
  ShareBrand.whatsapp => FontAwesomeIcons.whatsapp,
  ShareBrand.instagram => FontAwesomeIcons.instagram,
  ShareBrand.facebook => FontAwesomeIcons.facebookF,
  ShareBrand.telegram => FontAwesomeIcons.telegram,
};

/// White app logo, e.g. on a coloured circle.
class BrandLogo extends StatelessWidget {
  const BrandLogo(this.brand, {super.key, this.size = 22, this.color = const Color(0xFFFFFFFF)});

  final ShareBrand brand;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => FaIcon(_logo(brand), size: size, color: color);
}

/// Background of an app's circle: a colour, or Instagram's gradient.
BoxDecoration brandCircle(ShareBrand b, {Color? ring, double ringWidth = 0}) => BoxDecoration(
  shape: BoxShape.circle,
  color: switch (b) {
    ShareBrand.whatsapp => BrandColors.whatsapp,
    ShareBrand.facebook => BrandColors.facebook,
    ShareBrand.telegram => BrandColors.telegram,
    ShareBrand.instagram => null,
  },
  gradient: b == ShareBrand.instagram ? BrandColors.instagram : null,
  border: ring == null ? null : Border.all(color: ring, width: ringWidth),
);

/// A round app badge: coloured circle with the white logo in the middle.
class BrandBadge extends StatelessWidget {
  const BrandBadge(this.brand, {super.key, this.size = 36, this.ring, this.ringWidth = 2});

  final ShareBrand brand;
  final double size;

  /// Optional outline, e.g. the card colour so overlapping badges separate.
  final Color? ring;
  final double ringWidth;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: brandCircle(brand, ring: ring, ringWidth: ring == null ? 0 : ringWidth),
    child: BrandLogo(brand, size: size * 0.5),
  );
}
