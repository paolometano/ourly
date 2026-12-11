import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

class OurlyMediaAsset {
  const OurlyMediaAsset({
    required this.secureUrl,
    this.publicId,
    this.resourceType,
    this.format,
    this.bytes,
  });

  final String secureUrl;
  final String? publicId;
  final String? resourceType;
  final String? format;
  final int? bytes;
}

class OurlyMedia {
  static const _signedUploadsEnabled = bool.fromEnvironment(
    'OURLY_SIGNED_MEDIA_UPLOADS',
    defaultValue: false,
  );
  static const _workerUrl = String.fromEnvironment(
    'OURLY_MEDIA_WORKER_URL',
    defaultValue:
        'https://ourly-notifications.paomedelmetano.workers.dev/media/sign',
  );
  static const _cloudName = 'b8nacntv';
  static const _mib = 1024 * 1024;

  static Future<OurlyMediaAsset> upload(
    XFile file, {
    String type = 'image',
    required String purpose,
    String? coupleId,
  }) async {
    if (!const {'image', 'video', 'audio'}.contains(type)) {
      throw const FormatException('Unsupported media type.');
    }
    if (!const {'chat', 'memory', 'bucket', 'profile'}.contains(purpose) ||
        (purpose == 'profile' ? coupleId != null : coupleId == null)) {
      throw const FormatException('Invalid media ownership.');
    }

    final bytes = await file.readAsBytes();
    final limit = type == 'image' ? 10 : 50;
    if (bytes.isEmpty || bytes.length > limit * _mib) {
      throw Exception(
        'Choose a ${type == 'image' ? 'photo' : 'file'} under $limit MB.',
      );
    }
    if (!_signedUploadsEnabled) {
      return _uploadLegacy(file, bytes, type: type, limit: limit);
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) throw Exception('Sign in before uploading media.');
    final uploadId = _newUploadId();
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final token = await user.getIdToken();
        final signingResponse = await http
            .post(
              Uri.parse(_workerUrl),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'purpose': purpose,
                'coupleId': coupleId ?? '',
                'mediaType': type,
                'uploadId': uploadId,
              }),
            )
            .timeout(const Duration(minutes: 2));
        if (signingResponse.statusCode >= 500) {
          lastError = Exception('The media service is temporarily unavailable.');
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 400));
            continue;
          }
        }
        if (signingResponse.statusCode < 200 ||
            signingResponse.statusCode >= 300) {
          final error = _errorCode(signingResponse.body);
          throw Exception(_messageFor(error, signingResponse.statusCode));
        }
        final signingValue = jsonDecode(signingResponse.body);
        if (signingValue is! Map<String, dynamic>) {
          throw const FormatException('The media service returned invalid data.');
        }
        final signed = _validateSigningResponse(
          signingValue,
          type: type,
          purpose: purpose,
          coupleId: coupleId,
          uploadId: uploadId,
        );
        final uploadRequest = http.MultipartRequest(
          'POST',
          Uri.parse(
            'https://api.cloudinary.com/v1_1/$_cloudName/${signed.resourceType}/upload',
          ),
        )
          ..fields['api_key'] = signed.apiKey
          ..fields['signature'] = signed.signature
          ..fields['timestamp'] = signed.timestamp
          ..fields['upload_preset'] = signed.uploadPreset
          ..fields['public_id'] = signed.publicId
          ..fields['overwrite'] = 'true'
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: file.name),
          );
        final cloudinaryResponse = await http.Response.fromStream(
          await uploadRequest.send().timeout(const Duration(minutes: 2)),
        ).timeout(const Duration(minutes: 2));
        if (cloudinaryResponse.statusCode >= 500) {
          lastError = Exception('Cloudinary is temporarily unavailable.');
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 400));
            continue;
          }
        }
        if (cloudinaryResponse.statusCode < 200 ||
            cloudinaryResponse.statusCode >= 300) {
          throw Exception(
            _messageFor(
              _errorCode(cloudinaryResponse.body),
              cloudinaryResponse.statusCode,
            ),
          );
        }
        final cloudinaryValue = jsonDecode(cloudinaryResponse.body);
        if (cloudinaryValue is! Map<String, dynamic>) {
          throw const FormatException('Cloudinary returned invalid asset data.');
        }
        return validateCloudinaryResponse(
          cloudinaryValue,
          publicId: signed.publicId,
          resourceType: signed.resourceType,
          allowedFormats: signed.allowedFormats,
          expectedBytes: bytes.length,
          maxFileSize: signed.maxFileSize,
          purpose: purpose,
          coupleId: coupleId,
        );
      } on http.ClientException catch (error) {
        lastError = error;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          continue;
        }
      } on TimeoutException catch (error) {
        lastError = error;
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          continue;
        }
      }
    }
    throw Exception('Unable to upload. Please try again: $lastError');
  }

  static _SignedUpload _validateSigningResponse(
    Map<String, dynamic> value, {
    required String type,
    required String purpose,
    required String? coupleId,
    required String uploadId,
  }) {
    final formats = switch (type) {
      'image' => const ['jpg', 'jpeg', 'png', 'webp', 'gif'],
      'video' => const ['mp4', 'mov', 'webm', '3gp'],
      'audio' => const ['m4a', 'mp3', 'wav', 'aac', 'mp4'],
      _ => const <String>[],
    };
    final maxFileSize = (type == 'image' ? 10 : 50) * _mib;
    final resourceType = type == 'image' ? 'image' : 'video';
    final preset = switch (type) {
      'image' => 'ourly_signed_image',
      'video' => 'ourly_signed_video',
      'audio' => 'ourly_signed_audio',
      _ => '',
    };
    final apiKey = value['apiKey'];
    final timestamp = value['timestamp'];
    final signature = value['signature'];
    final publicId = value['publicId'];
    final expectedPrefix = purpose == 'profile'
        ? 'ourly/profile/accounts/'
        : 'ourly/$purpose/$coupleId/';
    final returnedFormats = value['allowedFormats'];
    if (value['cloudName'] != _cloudName ||
        value['resourceType'] != resourceType ||
        value['uploadPreset'] != preset ||
        value['maxFileSize'] != maxFileSize ||
        value['overwrite'] != true ||
        apiKey is! String ||
        apiKey.isEmpty ||
        timestamp is! String ||
        !RegExp(r'^[0-9]{9,12}$').hasMatch(timestamp) ||
        signature is! String ||
        !RegExp(r'^[a-f0-9]{40}$').hasMatch(signature) ||
        publicId is! String ||
        !publicId.startsWith(expectedPrefix) ||
        !publicId.endsWith('/$uploadId') ||
        returnedFormats is! List ||
        returnedFormats.length != formats.length ||
        !returnedFormats.every((format) => formats.contains(format))) {
      throw const FormatException('The media service returned invalid signing data.');
    }
    return _SignedUpload(
      apiKey: apiKey,
      timestamp: timestamp,
      signature: signature,
      publicId: publicId,
      resourceType: resourceType,
      uploadPreset: preset,
      allowedFormats: formats.toSet(),
      maxFileSize: maxFileSize,
    );
  }

  static OurlyMediaAsset validateCloudinaryResponse(
    Map<String, dynamic> value, {
    required String publicId,
    required String resourceType,
    required Set<String> allowedFormats,
    required int expectedBytes,
    required int maxFileSize,
    required String purpose,
    required String? coupleId,
  }) {
    final secureUrl = value['secure_url'];
    final returnedPublicId = value['public_id'];
    final returnedResourceType = value['resource_type'];
    final format = value['format'];
    final bytes = value['bytes'];
    final createdAt = value['created_at'];
    final expectedPrefix = purpose == 'profile'
        ? 'ourly/profile/accounts/'
        : 'ourly/$purpose/$coupleId/';
    if (secureUrl is! String ||
        returnedPublicId != publicId ||
        !publicId.startsWith(expectedPrefix) ||
        returnedResourceType != resourceType ||
        format is! String ||
        !allowedFormats.contains(format) ||
        bytes is! int ||
        bytes <= 0 ||
        bytes > expectedBytes ||
        bytes > maxFileSize ||
        createdAt is! String ||
        DateTime.tryParse(createdAt) == null) {
      throw const FormatException('Cloudinary returned invalid asset data.');
    }
    final uri = Uri.tryParse(secureUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != 'res.cloudinary.com' ||
        uri.hasQuery ||
        uri.hasFragment ||
        !uri.path.startsWith('/$_cloudName/$resourceType/upload/') ||
        !uri.path.endsWith('/$publicId.$format')) {
      throw const FormatException('Cloudinary returned an unsafe media URL.');
    }
    return OurlyMediaAsset(
      secureUrl: secureUrl,
      publicId: publicId,
      resourceType: resourceType,
      format: format,
      bytes: bytes,
    );
  }

  static Future<OurlyMediaAsset> _uploadLegacy(
    XFile file,
    List<int> bytes, {
    required String type,
    required int limit,
  }) async {
    final resourceType = type == 'image' ? 'image' : 'video';
    final request =
        http.MultipartRequest(
            'POST',
            Uri.parse(
              'https://api.cloudinary.com/v1_1/$_cloudName/$resourceType/upload',
            ),
          )
          ..fields['upload_preset'] = 'ourly_memories'
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: file.name),
          );
    final response = await http.Response.fromStream(await request.send())
        .timeout(const Duration(minutes: 2));
    final result = jsonDecode(response.body);
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        result is! Map<String, dynamic> ||
        result['secure_url'] is! String ||
        result['resource_type'] != resourceType ||
        result['format'] is! String ||
        result['bytes'] is! int ||
        result['bytes'] <= 0 ||
        result['bytes'] > limit * _mib ||
        !_legacyUrlIsValid(result['secure_url'] as String, resourceType)) {
      final error = result is Map ? result['error'] : null;
      throw Exception(_messageFor(error, response.statusCode));
    }
    return OurlyMediaAsset(
      secureUrl: result['secure_url'] as String,
      resourceType: resourceType,
      format: result['format'] as String,
      bytes: result['bytes'] as int,
    );
  }

  static bool _legacyUrlIsValid(String value, String resourceType) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'res.cloudinary.com' &&
        uri.path.startsWith('/$_cloudName/$resourceType/upload/') &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  static String? _errorCode(String body) {
    try {
      final value = jsonDecode(body);
      return value is Map && value['error'] is String
          ? value['error'] as String
          : null;
    } on FormatException {
      return null;
    }
  }

  static String _messageFor(String? error, int status) {
    if (error == 'upload_rate_limited') {
      return 'Too many uploads. Wait a minute and try again.';
    }
    if (error == 'invalid_media_intent') {
      return 'This media upload request is invalid.';
    }
    if (error == 'not_a_couple_member') {
      return 'Only current couple members can upload shared media.';
    }
    return status == 413
        ? 'The selected file is too large.'
        : 'Unable to upload. Please try again.';
  }

  static String _newUploadId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final value = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}

class _SignedUpload {
  const _SignedUpload({
    required this.apiKey,
    required this.timestamp,
    required this.signature,
    required this.publicId,
    required this.resourceType,
    required this.uploadPreset,
    required this.allowedFormats,
    required this.maxFileSize,
  });

  final String apiKey;
  final String timestamp;
  final String signature;
  final String publicId;
  final String resourceType;
  final String uploadPreset;
  final Set<String> allowedFormats;
  final int maxFileSize;
}
