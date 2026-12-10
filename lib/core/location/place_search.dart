import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'package:safecircle/core/location/location_service.dart';
import 'package:safecircle/core/widgets/sc_tiles.dart';

/// One match for what the user is typing, shown in the list under the
/// address field: [title] on top ("Lincoln High School"), [subtitle] under
/// it ("100 Lincoln Ave, Springfield, NJ, USA").
class PlaceSuggestion {
  const PlaceSuggestion({
    required this.title,
    required this.subtitle,
    required this.lat,
    required this.lng,
    this.isPoi = false,
  });

  final String title;
  final String subtitle;
  final double lat;
  final double lng;

  /// A named place (a school, a shop, a park) rather than a street address,
  /// so its title makes a good name for the saved place.
  final bool isPoi;

  /// The whole line, for the address shown under the map once picked.
  String get label => subtitle.isEmpty ? title : '$title, $subtitle';
}

/// Suggests places as the user types.
abstract class PlaceSearch {
  /// Matches for [query], best first. [nearLat]/[nearLng] put nearby places
  /// first. Empty when nothing matches or the search can't be reached.
  Future<List<PlaceSuggestion>> suggest(String query,
      {double? nearLat, double? nearLng, String? language});
}

final placeSearchProvider = Provider<PlaceSearch>((ref) =>
    kMapTilerKey.isEmpty ? DeviceGeocoderSearch() : MapTilerSearch(kMapTilerKey));

/// MapTiler's geocoding, from the same key as the map tiles: it matches
/// partly typed words and knows business and landmark names.
class MapTilerSearch implements PlaceSearch {
  MapTilerSearch(this.key, {http.Client? client}) : _client = client ?? http.Client();

  final String key;
  final http.Client _client;

  @override
  Future<List<PlaceSuggestion>> suggest(String query,
      {double? nearLat, double? nearLng, String? language}) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    final uri = Uri.https('api.maptiler.com', '/geocoding/${Uri.encodeComponent(q)}.json', {
      'key': key,
      'autocomplete': 'true',
      'fuzzyMatch': 'true',
      'limit': '6',
      'proximity': nearLat != null && nearLng != null ? '$nearLng,$nearLat' : 'ip',
      if (language != null) 'language': language,
    });
    try {
      final res = await _client.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];
      return parseMapTilerResults(res.body);
    } catch (_) {
      return const [];
    }
  }
}

/// Reads MapTiler's GeoJSON answer into suggestions.
List<PlaceSuggestion> parseMapTilerResults(String body) {
  final json = jsonDecode(body);
  final features = json is Map ? json['features'] : null;
  if (features is! List) return const [];
  final out = <PlaceSuggestion>[];
  for (final f in features) {
    if (f is! Map) continue;
    final center = f['center'];
    if (center is! List || center.length < 2) continue;
    final lng = (center[0] as num).toDouble();
    final lat = (center[1] as num).toDouble();
    final full = (f['place_name'] ?? '').toString();
    var title = (f['text'] ?? '').toString();
    final types = f['place_type'];
    final isPoi = types is List && types.contains('poi');
    // A street address's text is only the street: show the house number too.
    final number = (f['address'] ?? '').toString();
    if (!isPoi && number.isNotEmpty && !title.contains(number)) {
      title = full.startsWith(number) ? '$number $title' : '$title $number';
    }
    if (title.isEmpty) title = full;
    var subtitle = full;
    for (final lead in [title, (f['text'] ?? '').toString()]) {
      if (lead.isNotEmpty && subtitle.startsWith(lead)) {
        subtitle = subtitle.substring(lead.length).replaceFirst(RegExp(r'^[,\s]+'), '');
        break;
      }
    }
    out.add(PlaceSuggestion(title: title, subtitle: subtitle, lat: lat, lng: lng, isPoi: isPoi));
  }
  return out;
}

/// The phone's own geocoder, for builds without a MapTiler key. It needs a
/// fuller address than MapTiler, so it only runs once the user pauses.
class DeviceGeocoderSearch implements PlaceSearch {
  @override
  Future<List<PlaceSuggestion>> suggest(String query,
      {double? nearLat, double? nearLng, String? language}) async {
    if (query.trim().length < 4) return const [];
    final found = await LocationService.instance.search(query);
    return [
      for (final f in found)
        PlaceSuggestion(title: f.label, subtitle: '', lat: f.lat, lng: f.lng),
    ];
  }
}
