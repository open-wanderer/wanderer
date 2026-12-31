import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:wanderer/components/base/wanderer_photo.dart';

/// The square cover photo of a trail in a list, or a placeholder without one.
class TrailThumbnail extends StatelessWidget {
  /// A photo on this device; takes precedence over [networkUrl].
  final String? localFile;
  final String? networkUrl;
  final double size;

  const TrailThumbnail({
    super.key,
    this.localFile,
    this.networkUrl,
    this.size = 90,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox.square(
        dimension: size,
        child: localFile != null
            ? WandererPhoto.file(localFile!, errorBuilder: _placeholder)
            : networkUrl != null
            ? WandererPhoto.network(networkUrl!, errorBuilder: _placeholder)
            : _placeholder(context),
      ),
    );
  }

  Widget _placeholder(BuildContext context) {
    return Container(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: Center(
        child: SvgPicture.asset(
          "assets/svgs/empty_state_trail_${Theme.of(context).brightness.name}.svg",
          semanticsLabel: 'wanderer logo',
          height: size * 4 / 9,
        ),
      ),
    );
  }
}
