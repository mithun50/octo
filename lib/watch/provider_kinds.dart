/// What kind of content a provider brings, for grouping it on the movies home and in
/// onboarding. The lists of known values live here and nowhere else.
library;

import 'models.dart';

/// Zenda-Cross providers that stream live TV channels and sports events (vega-providers
/// `providers/durbinLive` and `providers/liveTgTv`). Their posts open a details page with one
/// "Watch Live" link, and their streams are live HLS or DASH with no fixed duration.
const liveProviderValues = {'durbinLive', 'liveTgTv'};

/// True for a provider whose streams are live (see [liveProviderValues]).
bool isLiveProviderValue(String value) => liveProviderValues.contains(value);

/// True for an installed live TV or sports provider.
bool isLiveProvider(InstalledProvider p) => isLiveProviderValue(p.value);

/// True for a provider of manifest type `anime`.
bool isAnimeProvider(InstalledProvider p) => p.type.trim().toLowerCase() == 'anime';

/// The movies home's grouping of a provider.
enum ProviderKind {
  /// Movies and shows.
  general,

  /// Manifest type `anime`.
  anime,

  /// Live TV and sports.
  live,
}

ProviderKind providerKindOf(InstalledProvider p) {
  if (isLiveProvider(p)) return ProviderKind.live;
  if (isAnimeProvider(p)) return ProviderKind.anime;
  return ProviderKind.general;
}
