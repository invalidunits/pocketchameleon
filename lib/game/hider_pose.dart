import 'package:vector_math/vector_math_64.dart' as vm;

/// guy.glb as authored: feet at the origin, up along +Y, facing +X, about
/// 43 cm tall. In the game he is shrunk by [scale] to about the size of a kiwi.
class HiderModel {
  static const String uri = 'assets/models/guy.glb';

  /// His height in guy.glb, in metres.
  static const double authoredHeight = 0.434;

  /// How tall he is in the game, in metres: about a kiwi fruit.
  static const double gameHeight = 0.07;

  /// Applied to guy.glb (and the ring, which lives in his space) when drawn.
  static const double scale = gameHeight / authoredHeight;

  /// How far his back sits behind his origin (-X), in guy.glb metres.
  static const double backDepth = 0.048;

  /// Half his height in guy.glb metres, so the tapped point ends up at his
  /// middle.
  static const double halfHeight = 0.217;

  /// Ring shown around a spot that isn't locked in yet
  /// (from tool/generate_spot_marker.py). It lies in its YZ plane.
  static const String markerUri = 'assets/models/spot_marker.glb';

  /// Where the ring goes in the hider's own (unscaled) space: on the surface
  /// just behind his back, around his middle (lifted 5 mm before scaling so it
  /// doesn't flicker).
  static vm.Matrix4 get markerOffset =>
      vm.Matrix4.translationValues(-backDepth + 0.005, halfHeight, 0);
}

/// World pose for a hider placed at [point]: facing along the surface normal
/// with his back against the surface, centred on the point.
///
/// On walls he stands upright; on floors he lies on his back (on ceilings, on
/// his front) with his head pointing away from the [camera] that placed him.
/// [surfaceNormal] is null for hits without a reliable normal (feature points);
/// he then faces the camera.
vm.Matrix4 hiderPose({
  required vm.Vector3 point,
  vm.Vector3? surfaceNormal,
  vm.Matrix4? camera,
}) {
  final cameraPosition = camera?.getTranslation();
  // Cameras look down their -Z axis.
  final cameraForward = camera == null
      ? vm.Vector3(0, 0, -1)
      : (-camera.getColumn(2).xyz).normalized();

  var normal =
      surfaceNormal?.clone() ??
      (cameraPosition != null ? cameraPosition - point : -cameraForward);
  if (normal.length2 < 1e-12) normal = vm.Vector3(0, 1, 0);
  normal.normalize();

  vm.Vector3 perpendicular(vm.Vector3 v) => v - normal * normal.dot(v);
  var up = perpendicular(vm.Vector3(0, 1, 0)); // walls: stand upright
  if (up.length < 0.3) {
    up = perpendicular(cameraForward); // floors: head away from the placer
  }
  if (up.length < 1e-3) up = perpendicular(vm.Vector3(1, 0, 0));
  if (up.length < 1e-3) up = perpendicular(vm.Vector3(0, 0, 1));
  up.normalize();
  final side = normal.cross(up)..normalize(); // model +Z

  // The offsets are in guy.glb units; he is drawn at HiderModel.scale.
  final origin =
      point +
      normal * (HiderModel.backDepth * HiderModel.scale) -
      up * (HiderModel.halfHeight * HiderModel.scale);
  return vm.Matrix4(
    normal.x,
    normal.y,
    normal.z,
    0, // model +X: the way he faces
    up.x,
    up.y,
    up.z,
    0, //            model +Y: towards his head
    side.x,
    side.y,
    side.z,
    0,
    origin.x,
    origin.y,
    origin.z,
    1,
  );
}
