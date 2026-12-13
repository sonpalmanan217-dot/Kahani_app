/// Headers for every request the app sends to Supabase (REST, Auth, Edge
/// Functions). The ONLY place that builds them (test/supabase_keys_test.dart
/// checks that no other file sets `apikey` or puts a key in `Authorization`).
///
/// Supabase's API key (`sb_publishable_…`; a legacy anon key also works)
/// travels in the `apikey` header only. It is not a user token, and the new
/// keys are not JWTs: Supabase rejects them as `Authorization: Bearer`. The
/// `Authorization` header carries the signed-in (or anonymous) user's access
/// token, a JWT from Supabase Auth, or is left out entirely.
library;

import '../config.dart';

/// True for a Supabase API key (`sb_publishable_…`, `sb_secret_…`, …) or the
/// configured key itself: never a user token.
bool isSupabaseApiKey(String token, {String? apiKey}) =>
    token.startsWith('sb_') || token == (apiKey ?? AppConfig.supabasePublishableKey);

/// `apikey` = the publishable key; `Authorization: Bearer <accessToken>` only
/// for a user's access token (null, empty or an API key: no Authorization at
/// all). [json] adds `Content-Type: application/json`.
Map<String, String> supabaseHeaders({String? accessToken, bool json = false, String? apiKey}) {
  final key = apiKey ?? AppConfig.supabasePublishableKey;
  final token = accessToken?.trim() ?? '';
  final userToken = token.isNotEmpty && !token.contains(' ') && !isSupabaseApiKey(token, apiKey: key);
  return {'apikey': key, if (userToken) 'Authorization': 'Bearer $token', if (json) 'Content-Type': 'application/json'};
}
