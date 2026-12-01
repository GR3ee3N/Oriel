// Blocks in the loaded page's geometry while it loads. They don't shimmer:
// an animation costs a raster every frame on the boxes.

import '../ui.dart';

class Block extends StatelessWidget {
  const Block({super.key, this.width, required this.height, this.top = 0});
  final double? width;
  final double height, top;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(top: top),
        child: Container(width: width, height: height, decoration: BoxDecoration(color: C.surface, borderRadius: BorderRadius.circular(8))),
      );
}

/// A row of cards: artwork and two caption lines.
class SkeletonCards extends StatelessWidget {
  const SkeletonCards({super.key, required this.count, required this.width, required this.height});
  final int count;
  final double width, height;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: EdgeInsets.only(left: i > 0 ? 32 : 0),
            child: SizedBox(
              width: width,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Block(height: height),
                Block(width: width * 0.7, height: 24, top: 16),
                Block(width: width * 0.45, height: 20, top: 10),
              ]),
            ),
          ),
      ]);
}
