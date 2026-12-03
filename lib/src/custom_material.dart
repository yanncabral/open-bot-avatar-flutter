import 'dart:ui';

import 'volume.dart';

/// The orthographic view of a material's model.
typedef AvatarMaterialView = ({
  double cosYaw,
  double sinYaw,
  double cosPitch,
  double sinPitch,
});

/// An eye's outline and its tangent plane in the body model.
typedef AvatarMaterialEye = ({Path outline, EyePlane plane});

/// A body or SVG mark volume, or a vertical capsule centered at the origin.
sealed class AvatarMaterialShape {
  const AvatarMaterialShape();
  Rect get bounds;
}

final class AvatarMaterialVolume extends AvatarMaterialShape {
  const AvatarMaterialVolume(this.volume);

  /// Shared geometry. Treat the model and its paths as read-only.
  final AvatarVolume volume;

  @override
  Rect get bounds => volume.bounds;
}

final class AvatarMaterialCapsule extends AvatarMaterialShape {
  const AvatarMaterialCapsule(this.bounds);

  @override
  final Rect bounds;
  double get radius => bounds.width / 2;
}

/// Inputs for one body or mark, in the shape's model coordinates.
/// Marks use a front-facing view, no eyes, and the body color for both tints.
typedef AvatarMaterialRequest = ({
  AvatarMaterialShape shape,
  AvatarMaterialView view,
  Color color,
  Color eyeColor,
  List<AvatarMaterialEye> eyes,
  double pixelsPerUnit,
});

/// The image and its destination rectangle in the shape's model coordinates.
/// Flutter retains the pixels once the draw is recorded. The material owns
/// the image and must keep it alive until the synchronous paint completes.
typedef AvatarMaterialImage = ({Image image, Rect bounds});

/// Experimental raster finish for a widget or image export.
///
/// [render] runs synchronously during paint. Return a previously prepared or
/// synchronously rendered image, or null to use the flat finish for that shape.
/// The callback may cache immutable images using the request's shape, colors,
/// view and pixel density. An image must include the eyes and apply any tint
/// opacity from the request. The renderer retains mark images by shape, color
/// and density so repeated parts can share them across paints.
final class AvatarCustomMaterial {
  const AvatarCustomMaterial({
    required this.id,
    required this.render,
    this.margin = 0,
  }) : assert(margin >= 0 && margin < double.infinity);

  final String id;
  final AvatarMaterialImage? Function(AvatarMaterialRequest request) render;

  /// Extra room outside the avatar's envelope, in viewBox units.
  final double margin;
}
