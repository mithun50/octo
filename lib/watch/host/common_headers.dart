/// The headers providers start from (`providerContext.commonHeaders`), and
/// the base of every host `fetch`.
///
/// The Android values of vega-app@9ccc0c8 `src/lib/providers/headers.ts`.
/// Octo only targets Android, so the iOS branch is not ported.
library;

const Map<String, String> commonHeaders = {
  'sec-ch-ua':
      '"Not_A Brand";v="8", "Chromium";v="120", "Google Chrome";v="120"',
  'sec-ch-ua-mobile': '?1',
  'sec-ch-ua-platform': '"Android"',
  'User-Agent':
      'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
  'Accept-Language': 'en-US,en;q=0.9',
};
