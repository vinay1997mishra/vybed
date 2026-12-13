import 'package:vybed/infra/backend_api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const api = BackendApi();

  test('private user-info keys route to /api/user-files', () {
    expect(BackendApi.isPrivateUserFileKey('users/u123/dp/1.jpg'), isTrue);
    expect(
      BackendApi.isPrivateUserFileKey('users/u123/id-number/1.png'),
      isTrue,
    );
    expect(BackendApi.isPrivateUserFileKey('users/u123/sms/1.webp'), isTrue);
    expect(
      BackendApi.isPrivateUserFileKey('users/u123/misc/1.jpg'),
      isTrue,
    );
    expect(
      api.fileUrl('users/u123/dp/1731936000000.jpg'),
      '${BackendApi.origin}/api/user-files?key=users%2Fu123%2Fdp%2F1731936000000.jpg',
    );
    expect(
      api.userFileUrl('users/u123/id-number/1.jpg'),
      '${BackendApi.origin}/api/user-files?key=users%2Fu123%2Fid-number%2F1.jpg',
    );
  });

  test('public keys keep using /api/files', () {
    // Old public DP keys (users/<id>/avatar-...) stay on /api/files.
    expect(
      BackendApi.isPrivateUserFileKey('users/u123/avatar-1.jpg'),
      isFalse,
    );
    expect(
      api.fileUrl('users/u123/avatar-1.jpg'),
      '${BackendApi.origin}/api/files?key=users%2Fu123%2Favatar-1.jpg',
    );
    expect(
      BackendApi.isPrivateUserFileKey('vehicles/vip5-deer.mp4'),
      isFalse,
    );
    expect(
      api.fileUrl('vehicles/vip5-deer.mp4'),
      '${BackendApi.origin}/api/files?key=vehicles%2Fvip5-deer.mp4',
    );
    expect(BackendApi.isPrivateUserFileKey(''), isFalse);
    expect(BackendApi.isPrivateUserFileKey('users/u123/dp/'), isFalse);
  });

  test('catalog media keys use the GCloud /cdn route', () {
    expect(
      api.fileUrl('gifts/glass/bee.png'),
      '${BackendApi.origin}/cdn/gifts/glass/bee.png',
    );
    expect(
      api.fileUrl('gifts/svga/dragon.svga'),
      '${BackendApi.origin}/cdn/gifts/svga/dragon.svga',
    );
    expect(
      api.fileUrl('custom-gifts/owner-panel/x.png'),
      '${BackendApi.origin}/cdn/custom-gifts/owner-panel/x.png',
    );
    expect(
      api.fileUrl('custom-assets/vehicle/x/asset-1.mp4'),
      '${BackendApi.origin}/cdn/custom-assets/vehicle/x/asset-1.mp4',
    );
    expect(
      api.fileUrl('banners/promo-1.jpg'),
      '${BackendApi.origin}/cdn/banners/promo-1.jpg',
    );
    expect(
      api.fileUrl('room-themes/u123/theme-1.jpg'),
      '${BackendApi.origin}/cdn/room-themes/u123/theme-1.jpg',
    );
    // User/room/message media stays on /api/files (privacy rules).
    expect(
      api.fileUrl('rooms/r123/cover-1.jpg'),
      '${BackendApi.origin}/api/files?key=rooms%2Fr123%2Fcover-1.jpg',
    );
    expect(
      api.fileUrl('messages/m123/img-1.jpg'),
      '${BackendApi.origin}/api/files?key=messages%2Fm123%2Fimg-1.jpg',
    );
  });
}
