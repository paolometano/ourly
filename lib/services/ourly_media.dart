import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

/// Keeps the app's existing Cloudinary preset and uses it for chat attachments.
class OurlyMedia {
  static Future<String> upload(XFile file, {String type = 'image'}) async {
    final bytes = await file.readAsBytes();
    final limit = type == 'image' ? 10 : 50;
    if (bytes.isEmpty || bytes.length > limit * 1024 * 1024) {
      throw Exception(
        'Choose a ${type == 'image' ? 'photo' : 'file'} under $limit MB.',
      );
    }
    final request =
        http.MultipartRequest(
            'POST',
            Uri.parse(
              'https://api.cloudinary.com/v1_1/b8nacntv/${type == 'image' ? 'image' : 'video'}/upload',
            ),
          )
          ..fields['upload_preset'] = 'ourly_memories'
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: file.name),
          );
    final response = await http.Response.fromStream(await request.send())
        .timeout(const Duration(minutes: 2));
    final result = jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        result['secure_url'] is! String) {
      final error = result['error'] as Map<String, dynamic>?;
      throw Exception(
        error?['message'] ?? 'Unable to upload. Please try again.',
      );
    }
    return result['secure_url'] as String;
  }
}
