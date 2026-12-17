import 'package:flutter/material.dart';

import '../services/device_user_agent.dart';
import 'skeleton_loader.dart';

class NetworkImageBox extends StatelessWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Map<String, String>? headers;
  final Widget? overlay;

  const NetworkImageBox({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.headers,
    this.overlay,
  });

  @override
  Widget build(BuildContext context) {
    final child = url.isEmpty
        ? Container(
            width: width,
            height: height,
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const Icon(Icons.broken_image_outlined),
          )
        : Image.network(
            url,
            width: width,
            height: height,
            fit: fit,
            headers: {
              'User-Agent': deviceUserAgent,
              ...?headers,
            },
            loadingBuilder: (context, img, progress) {
              if (progress == null) return img;
              return SkeletonLoader(
                width: width ?? 120,
                height: height ?? 180,
                borderRadius: borderRadius ?? BorderRadius.zero,
              );
            },
            errorBuilder: (context, _, _) {
              return Container(
                width: width,
                height: height,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Icon(Icons.broken_image_outlined),
              );
            },
          );

    return ClipRRect(
      borderRadius: borderRadius ?? BorderRadius.zero,
      child: SizedBox(
        width: width,
        height: height,
        child: overlay == null
            ? child
            : Stack(
                fit: StackFit.expand,
                children: [
                  child,
                  overlay!,
                ],
              ),
      ),
    );
  }
}
