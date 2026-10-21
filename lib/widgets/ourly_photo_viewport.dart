import 'package:flutter/material.dart';

/// Give the zoom surface and image the full viewport even for small originals.
class OurlyPhotoViewport extends StatelessWidget {
  const OurlyPhotoViewport({super.key, required this.image});
  final ImageProvider image;

  @override
  Widget build(BuildContext context) => SizedBox.expand(
    child: InteractiveViewer(
      minScale: 1,
      maxScale: 5,
      child: SizedBox.expand(
        child: Image(
          image: image,
          fit: BoxFit.contain,
          alignment: Alignment.center,
          loadingBuilder: (_, child, progress) => progress == null
              ? child
              : const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
          errorBuilder: (_, _, _) => const Center(
            child: Icon(
              Icons.broken_image_outlined,
              color: Colors.white54,
              size: 60,
            ),
          ),
        ),
      ),
    ),
  );
}
