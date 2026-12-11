import 'package:flutter_test/flutter_test.dart';
import 'package:our_app/services/ourly_media.dart';

void main() {
  const publicId =
      'ourly/memory/c1/0123456789abcdef0123/12345678-1234-4234-8234-123456789abc';

  Map<String, dynamic> asset({
    String secureUrl =
        'https://res.cloudinary.com/b8nacntv/image/upload/v123/$publicId.jpg',
    String returnedId = publicId,
    String resourceType = 'image',
    String format = 'jpg',
    int bytes = 9,
    String createdAt = '2026-10-25T00:00:00Z',
  }) => {
    'secure_url': secureUrl,
    'public_id': returnedId,
    'resource_type': resourceType,
    'format': format,
    'bytes': bytes,
    'created_at': createdAt,
  };

  OurlyMediaAsset validate(Map<String, dynamic> value) =>
      OurlyMedia.validateCloudinaryResponse(
        value,
        publicId: publicId,
        resourceType: 'image',
        allowedFormats: const {'jpg', 'jpeg', 'png', 'webp', 'gif'},
        expectedBytes: 9,
        maxFileSize: 10 * 1024 * 1024,
        purpose: 'memory',
        coupleId: 'c1',
      );

  test('accepts a Cloudinary response matching the signed asset', () {
    final result = validate(asset());
    expect(result.publicId, publicId);
    expect(result.resourceType, 'image');
    expect(result.format, 'jpg');
    expect(result.bytes, 9);
    expect(result.secureUrl, contains(publicId));
  });

  test('rejects wrong IDs, delivery hosts, formats, and resource types', () {
    expect(
      () => validate(asset(returnedId: 'untrusted/asset')),
      throwsFormatException,
    );
    expect(
      () =>
          validate(asset(secureUrl: 'https://attacker.example/$publicId.jpg')),
      throwsFormatException,
    );
    expect(() => validate(asset(format: 'svg')), throwsFormatException);
    expect(() => validate(asset(resourceType: 'video')), throwsFormatException);
    expect(
      () => validate(
        asset(
          secureUrl:
              'https://res.cloudinary.com/other-cloud/image/upload/v123/$publicId.jpg',
        ),
      ),
      throwsFormatException,
    );
  });

  test('rejects invalid sizes, missing timestamps, and URL modifiers', () {
    expect(() => validate(asset(bytes: 10)), throwsFormatException);
    expect(
      () => validate(asset(bytes: 10 * 1024 * 1024 + 1)),
      throwsFormatException,
    );
    expect(() => validate(asset(createdAt: 'invalid')), throwsFormatException);
    expect(
      () => validate(
        asset(
          secureUrl:
              'https://res.cloudinary.com/b8nacntv/image/upload/v123/$publicId.jpg?download=1',
        ),
      ),
      throwsFormatException,
    );
  });
}
