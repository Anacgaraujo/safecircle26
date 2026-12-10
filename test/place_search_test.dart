import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/location/place_search.dart';

void main() {
  test('reads named places and street addresses from MapTiler', () {
    const body = '''
{"type":"FeatureCollection","features":[
 {"text":"Lincoln High School","place_type":["poi"],"center":[-122.48,37.75],
  "place_name":"Lincoln High School, 2162 24th Ave, San Francisco, California, United States"},
 {"text":"Lincoln Way","address":"100","place_type":["address"],"center":[-122.46,37.76],
  "place_name":"100 Lincoln Way, San Francisco, California, United States"},
 {"text":"Hauptstraße","address":"5","place_type":["address"],"center":[13.4,52.5],
  "place_name":"Hauptstraße 5, Berlin, Germany"},
 {"text":"broken"}
]}''';
    final r = parseMapTilerResults(body);
    expect(r, hasLength(3));
    expect(r[0].title, 'Lincoln High School');
    expect(r[0].subtitle, '2162 24th Ave, San Francisco, California, United States');
    expect(r[0].isPoi, isTrue);
    expect(r[0].lat, 37.75);
    expect(r[0].lng, -122.48);
    expect(r[1].title, '100 Lincoln Way');
    expect(r[1].subtitle, 'San Francisco, California, United States');
    expect(r[1].isPoi, isFalse);
    expect(r[1].label, '100 Lincoln Way, San Francisco, California, United States');
    expect(r[2].title, 'Hauptstraße 5');
    expect(r[2].subtitle, 'Berlin, Germany');
  });

  test('a bad answer gives no suggestions', () {
    expect(parseMapTilerResults('{"message":"Invalid key"}'), isEmpty);
  });
}
