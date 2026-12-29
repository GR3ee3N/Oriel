import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oriel_emby/src/api.dart' as emby_api;
import 'package:oriel_emby/src/convert.dart' as emby_convert;
import 'package:oriel_jellyfin/src/convert.dart' as jf_convert;
import 'package:oriel_media/oriel_media.dart';
import 'package:oriel_plex/src/convert.dart' as plex_convert;
import 'package:oriel_silo/src/convert.dart' as silo_convert;
import 'package:oriel_tofa/src/convert.dart' as tofa_convert;
import 'package:oriel_ui/src/format.dart';
import 'package:oriel_ui/src/widgets/info.dart';
import 'package:oriel_ui/src/widgets/rating.dart';
import 'package:oriel_ui/src/widgets/tile.dart';

void main() {
  group('Plex rating conversion', () {
    test('reads critic and audience ratings with provider sources and units', () {
      final item = plex_convert.item({
        'ratingKey': '1',
        'type': 'movie',
        'title': 'Dune',
        'rating': 9.2,
        'ratingImage': 'rottentomatoes://image.rating.certified',
        'audienceRating': 8.6,
        'audienceRatingImage': 'rottentomatoes://image.rating.upright',
      });
      expect(item.ratings, const [
        Rating(9.2, source: RatingSource.rottenCertified, percent: true),
        Rating(8.6, source: RatingSource.rottenAudienceFresh, percent: true),
      ]);
      expect(item.ratings.map(ratingText), ['92%', '86%']);
    });

    test('maps every Plex ratingImage URI and formats IMDb as decimal and others as percent', () {
      final cases = <(String?, RatingSource, bool, String)>[
        ('imdb://image.rating', RatingSource.imdb, false, '8.4'),
        ('rottentomatoes://image.rating.certified', RatingSource.rottenCertified, true, '84%'),
        ('rottentomatoes://image.rating.ripe', RatingSource.rottenFresh, true, '84%'),
        ('rottentomatoes://image.rating.rotten', RatingSource.rottenRotten, true, '84%'),
        ('rottentomatoes://image.rating.upright', RatingSource.rottenAudienceFresh, true, '84%'),
        ('rottentomatoes://image.rating.spilled', RatingSource.rottenAudienceSpilled, true, '84%'),
        ('themoviedb://image.rating', RatingSource.tmdb, true, '84%'),
        ('thetvdb://image.rating', RatingSource.tvdb, true, '84%'),
        ('', RatingSource.star, true, '84%'),
        (null, RatingSource.star, true, '84%'),
      ];
      for (final (image, source, percent, formatted) in cases) {
        final item = plex_convert.item({
          'ratingKey': '1',
          'type': 'movie',
          'title': 'T',
          'rating': 8.4,
          if (image != null) 'ratingImage': image,
        });
        expect(item.ratings, [Rating(8.4, source: source, percent: percent)]);
        expect(ratingText(item.ratings.single), formatted);
      }
    });

    test('keeps rating-only items and episodes, and ignores zero ratings', () {
      final ep = plex_convert.item({
        'ratingKey': '2',
        'type': 'episode',
        'title': 'Pilot',
        'rating': 8.7,
        'ratingImage': 'imdb://image.rating',
        'audienceRating': 0,
      });
      expect(ep.ratings, const [Rating(8.7, source: RatingSource.imdb, percent: false)]);
      expect(ratingText(ep.ratings.single), '8.7');
    });
  });

  group('Other backends rating conversion', () {
    test('Jellyfin maps CriticRating and CommunityRating', () {
      final fresh = jf_convert.item({'Id': '1', 'Type': 'Movie', 'Name': 'A', 'CriticRating': 88, 'CommunityRating': 7.94});
      expect(fresh.ratings, const [
        Rating(8.8, source: RatingSource.rottenFresh, percent: true),
        Rating(7.9, source: RatingSource.star, percent: false),
      ]);
      expect(fresh.ratings.map(ratingText), ['88%', '7.9']);

      final rotten = jf_convert.item({'Id': '2', 'Type': 'Movie', 'Name': 'B', 'CriticRating': 42});
      expect(rotten.ratings, const [Rating(4.2, source: RatingSource.rottenRotten, percent: true)]);
      expect(ratingText(rotten.ratings.single), '42%');
    });

    test('Emby requests CriticRating and maps both scores', () {
      expect(emby_api.list.split(','), contains('CriticRating'));
      final item = emby_convert.item({'Id': '1', 'Type': 'Movie', 'Name': 'A', 'CriticRating': 60, 'CommunityRating': 8.1});
      expect(item.ratings, const [
        Rating(6.0, source: RatingSource.rottenFresh, percent: true),
        Rating(8.1, source: RatingSource.star, percent: false),
      ]);
    });

    test('Silo tags IMDb as decimal and falls back to TMDB as percent', () {
      final imdb = silo_convert.item({'content_id': '1', 'type': 'movie', 'title': 'A', 'rating_imdb': 8.2, 'rating_tmdb': 7.5});
      expect(imdb.ratings, const [Rating(8.2, source: RatingSource.imdb, percent: false)]);
      expect(ratingText(imdb.ratings.single), '8.2');

      final tmdb = silo_convert.item({'content_id': '2', 'type': 'movie', 'title': 'B', 'rating_tmdb': 7.5});
      expect(tmdb.ratings, const [Rating(7.5, source: RatingSource.tmdb, percent: true)]);
      expect(ratingText(tmdb.ratings.single), '75%');
    });

    test('Tofa shows IMDb and its audience score, and leaves out its popularity figure', () {
      final both = tofa_convert.item({'id': '1', 'media_type': 'movie', 'title': 'A', 'imdb_rating': 8.4, 'tofa_audience_rating': 86, 'rating': 148.1547});
      expect(both.ratings, const [
        Rating(8.4, source: RatingSource.imdb, percent: false),
        Rating(8.6, source: RatingSource.star, percent: true),
      ]);
      expect(both.ratings.map(ratingText), ['8.4', '86%']);

      final popular = tofa_convert.item({'id': '2', 'media_type': 'movie', 'title': 'B', 'rating': 26.1});
      expect(popular.ratings, isEmpty);
    });

    test("Tofa's Continue Watching keeps a show's scores off its episodes", () {
      final scores = {'imdb_rating': 8.9, 'tofa_audience_rating': 89};
      final episode = tofa_convert.continueItem({'media_id': 's1', 'season_id': 'se1', 'episode_id': 'e1', 'title': 'Show', 'episode_title': 'Pilot', ...scores});
      expect(episode.kind, Kind.episode);
      expect(episode.ratings, isEmpty);
      final movie = tofa_convert.continueItem({'media_id': 'm1', 'media_type': 'movie', 'title': 'Film', ...scores});
      expect(movie.ratings.map(ratingText), ['8.9', '89%']);
    });
  });

  group('Rating widgets', () {
    Widget wrap(Widget child) => Directionality(textDirection: TextDirection.ltr, child: child);

    testWidgets('MetaLine shows ratings on movies, shows and episodes', (tester) async {
      final ep = Item(
        id: 'e1',
        kind: Kind.episode,
        title: 'Pilot',
        season: const Ref('s1', number: 1),
        number: 1,
        duration: 2700000,
        ratings: const [
          Rating(9.1, source: RatingSource.rottenCertified, percent: true),
          Rating(8.5, source: RatingSource.rottenAudienceFresh, percent: true),
        ],
      );
      await tester.pumpWidget(wrap(MetaLine(metaFor(ep))));
      expect(find.text('91%'), findsOneWidget);
      expect(find.text('85%'), findsOneWidget);
      expect(find.byType(RatingIcon), findsNWidgets(2));
    });

    testWidgets('a long episode title is cut before the duration, ratings and time left', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> show(double width, String title) => tester.pumpWidget(wrap(Center(
            child: SizedBox(
              width: width,
              child: MetaLine(metaFor(Item(
                id: 'e1',
                kind: Kind.episode,
                title: title,
                season: const Ref('s1', number: 1),
                number: 1,
                duration: 2700000,
                position: 600000,
                ratings: const [Rating(9.1, source: RatingSource.rottenFresh, percent: true), Rating(8.5, source: RatingSource.rottenAudienceFresh, percent: true)],
              ))),
            ),
          )));
      RenderParagraph paragraph(String text) =>
          tester.renderObject<RenderParagraph>(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains(text)));

      await show(1200, 'Pilot');
      expect(paragraph('Pilot').didExceedMaxLines, isFalse);

      await show(1200, 'A Very Long Episode Title That Needs Far More Room Than The Line Has');
      expect(tester.takeException(), isNull);
      expect(paragraph('A Very Long').didExceedMaxLines, isTrue);
      final end = paragraph('35 min left');
      expect(end.didExceedMaxLines, isFalse);
      expect(end.text.toPlainText(), contains('45 min'));
      final line = tester.getRect(find.byType(MetaLine));
      expect(tester.getRect(find.byType(RatingsRow)).right, lessThan(line.right));
      expect(end.localToGlobal(end.size.bottomRight(Offset.zero)).dx, lessThanOrEqualTo(line.right));
    });

    testWidgets('Tile leads with the audience score, which servers sort by', (tester) async {
      await tester.pumpWidget(wrap(Tile(
        item: Item(id: 'm1', kind: Kind.movie, title: 'Arrival', ratings: const [
          Rating(7.2, source: RatingSource.rottenFresh, percent: true),
          Rating(9.5, source: RatingSource.rottenAudienceFresh, percent: true),
        ]),
        showRating: true,
        onSelect: () {},
      )));
      expect(tester.getRect(find.text('95%')).left, lessThan(tester.getRect(find.text('72%')).left));
      await tester.pump(const Duration(milliseconds: 350));
    });

    testWidgets('Tile shows ratings instead of subtitle when showRating is true', (tester) async {
      final movie = Item(
        id: 'm1',
        kind: Kind.movie,
        title: 'Arrival',
        year: 2016,
        duration: 6960000,
        ratings: const [Rating(7.9, source: RatingSource.imdb, percent: false)],
      );
      await tester.pumpWidget(wrap(Tile(item: movie, showRating: true, onSelect: () {})));
      expect(find.text('IMDb'), findsOneWidget);
      expect(find.text('7.9'), findsOneWidget);
      expect(find.textContaining('2016'), findsNothing);

      final unrated = Item(id: 'm2', kind: Kind.movie, title: 'Unknown', year: 2020);
      await tester.pumpWidget(wrap(Tile(item: unrated, showRating: true, onSelect: () {})));
      expect(find.text('2020'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 350));
    });
  });
}
