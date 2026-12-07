import 'package:flutter_test/flutter_test.dart';
import 'package:pocketchameleon/game/hider_pose.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

/// A camera at [position] looking along [forward] (cameras look down -Z).
vm.Matrix4 cameraLooking(vm.Vector3 position, vm.Vector3 forward) {
  final back = (-forward).normalized();
  var right = vm.Vector3(0, 1, 0).cross(back);
  if (right.length2 < 1e-9) right = vm.Vector3(1, 0, 0);
  right.normalize();
  final up = back.cross(right)..normalize();
  return vm.Matrix4(
    right.x,
    right.y,
    right.z,
    0,
    up.x,
    up.y,
    up.z,
    0,
    back.x,
    back.y,
    back.z,
    0,
    position.x,
    position.y,
    position.z,
    1,
  );
}

vm.Vector3 facing(vm.Matrix4 m) => m.getColumn(0).xyz;
vm.Vector3 head(vm.Matrix4 m) => m.getColumn(1).xyz;

void expectVec(vm.Vector3 actual, vm.Vector3 expected) {
  expect(
    (actual - expected).length,
    lessThan(1e-6),
    reason: '$actual != $expected',
  );
}

void main() {
  final point = vm.Vector3(1, 0.5, -2);

  test('wall: upright, facing out of the wall, back on it, centred', () {
    final normal = vm.Vector3(0, 0, 1); // wall facing +Z
    final pose = hiderPose(
      point: point,
      surfaceNormal: normal,
      camera: cameraLooking(vm.Vector3(1, 1.4, 0), vm.Vector3(0, -0.3, -1)),
    );
    expectVec(facing(pose), normal);
    expectVec(head(pose), vm.Vector3(0, 1, 0));
    // His back (model x = -backDepth) touches the wall at the tapped height middle.
    final backMiddle = pose.transformed3(
      vm.Vector3(-HiderModel.backDepth, HiderModel.halfHeight, 0) *
          HiderModel.scale, // he is drawn at HiderModel.scale
    );
    expectVec(backMiddle, point);
  });

  test('floor: lying on his back, head away from the placer', () {
    final pose = hiderPose(
      point: vm.Vector3(0, 0, -1),
      surfaceNormal: vm.Vector3(0, 1, 0),
      camera: cameraLooking(vm.Vector3(0, 1.4, 0), vm.Vector3(0, -1, -1)),
    );
    expectVec(facing(pose), vm.Vector3(0, 1, 0)); // face up
    expectVec(head(pose), vm.Vector3(0, 0, -1)); // head away from the camera
    // Back on the floor.
    final back = pose.transformed3(
      vm.Vector3(-HiderModel.backDepth, HiderModel.halfHeight, 0) *
          HiderModel.scale, // he is drawn at HiderModel.scale
    );
    expect(back.y.abs(), lessThan(1e-6));
  });

  test('ceiling: lying face down', () {
    final pose = hiderPose(
      point: vm.Vector3(0, 2.5, -1),
      surfaceNormal: vm.Vector3(0, -1, 0),
      camera: cameraLooking(vm.Vector3(0, 1.4, 0), vm.Vector3(0, 1, -1)),
    );
    expectVec(facing(pose), vm.Vector3(0, -1, 0));
    expect(head(pose).y.abs(), lessThan(1e-6));
  });

  test('rotation is a proper rotation (no mirroring or scale)', () {
    for (final n in [
      vm.Vector3(0, 0, 1),
      vm.Vector3(1, 0, 0),
      vm.Vector3(0, 1, 0),
      vm.Vector3(0.3, 0.8, -0.5),
    ]) {
      final r = hiderPose(
        point: point,
        surfaceNormal: n,
        camera: cameraLooking(vm.Vector3.zero(), vm.Vector3(0, -0.5, -1)),
      ).getRotation();
      expect(r.determinant(), closeTo(1, 1e-6));
      final q = vm.Quaternion.fromRotation(r);
      expect(
        (vm.Matrix4.compose(
                  vm.Vector3.zero(),
                  q,
                  vm.Vector3.all(1),
                ).getRotation() -
                r)
            .absoluteError(vm.Matrix3.zero()),
        lessThan(1e-6),
      );
    }
  });

  test('feature point without a normal faces the camera', () {
    final cam = vm.Vector3(0, 1.5, 0);
    final pose = hiderPose(
      point: vm.Vector3(0, 1.5, -2),
      camera: cameraLooking(cam, vm.Vector3(0, 0, -1)),
    );
    expectVec(facing(pose), vm.Vector3(0, 0, 1));
    expectVec(head(pose), vm.Vector3(0, 1, 0));
  });

  group('nearestAlongRay (forgiving find taps)', () {
    final eye = vm.Vector3(0, 1.5, 0);

    test('a tap just beside a hider finds him', () {
      // Hider 1 m ahead; the tap lands on the wall 5 cm to his side (~2.9°).
      final found = nearestAlongRay(
        eye: eye,
        through: vm.Vector3(0.05, 1.5, -1.2),
        targets: {2: vm.Vector3(0, 1.5, -1)},
      );
      expect(found, 2);
    });

    test('a tap far from every hider finds nobody', () {
      final found = nearestAlongRay(
        eye: eye,
        through: vm.Vector3(0.5, 1.5, -1), // ~26.6° off
        targets: {2: vm.Vector3(0, 1.5, -1)},
      );
      expect(found, isNull);
    });

    test('picks the hider closest to the tap direction', () {
      final found = nearestAlongRay(
        eye: eye,
        through: vm.Vector3(0.04, 1.5, -1),
        targets: {1: vm.Vector3(-0.06, 1.5, -1), 3: vm.Vector3(0.05, 1.5, -1)},
      );
      expect(found, 3);
    });

    test('ignores hiders behind the camera', () {
      final found = nearestAlongRay(
        eye: eye,
        through: vm.Vector3(0, 1.5, -1),
        targets: {1: vm.Vector3(0, 1.5, 1)},
      );
      expect(found, isNull);
    });
  });
}
