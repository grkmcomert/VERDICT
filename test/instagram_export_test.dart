import 'package:flutter_test/flutter_test.dart';
import 'package:unfollowerscurrent/instagram_export.dart';

void main() {
  test('combines follower pages and both following username formats', () {
    final data = InstagramExport()
      ..add('followers_2.json', '[{"string_list_data":[{"value":"B"}]}]')
      ..add('followers_1.json', '[{"string_list_data":[{"value":"A"}]}]')
      ..add('following.json',
          '{"relationships_following":[{"title":"B","string_list_data":[{"href":"https://www.instagram.com/b/"}]},{"string_list_data":[{"value":"C"}]}]}')
      ..validate();
    expect(data.followers.keys.toSet(), {'a', 'b'});
    expect(data.following.keys.toSet().difference(data.followers.keys.toSet()),
        {'c'});
  });

  test('accepts a complete export for an empty account', () {
    InstagramExport()
      ..add('followers.json', '[]')
      ..add('following.json', '{"relationships_following":[]}')
      ..validate();
  });

  test('rejects missing files, skipped pages and malformed profiles', () {
    final data = InstagramExport()..add('followers_2.json', '[]');
    expect(data.validate, throwsFormatException);
    data.add('following.json', '{"relationships_following":[]}');
    expect(data.validate, throwsFormatException);
    expect(() => data.add('followers_1.json', '[{}]'), throwsFormatException);
  });
}
