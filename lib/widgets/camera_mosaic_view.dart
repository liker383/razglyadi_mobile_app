import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class CameraMosaicTileData {
  final int cameraId;
  final String title;
  final bool isFocused;
  final bool isLoading;
  final bool isPlaying;
  final String? error;
  final RTCVideoRenderer? renderer;
  final VideoController? httpVideoController;

  const CameraMosaicTileData({
    required this.cameraId,
    required this.title,
    required this.isFocused,
    required this.isLoading,
    required this.isPlaying,
    required this.error,
    required this.renderer,
    required this.httpVideoController,
  });
}

class CameraMosaicView extends StatelessWidget {
  final List<CameraMosaicTileData> tiles;
  final Widget Function(CameraMosaicTileData tile) placeholderBuilder;
  final ValueChanged<int> onSelect;
  final int gridColumns;
  final ScrollController? scrollController;

  const CameraMosaicView({
    super.key,
    required this.tiles,
    required this.placeholderBuilder,
    required this.onSelect,
    required this.gridColumns,
    this.scrollController,
  });

  int _gridColumns(double maxWidth) {
    if (gridColumns > 0) return gridColumns;
    if (tiles.length <= 1) return 1;
    if (tiles.length == 2) return 2;
    return 3;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = _gridColumns(constraints.maxWidth);
        final tileAspectRatio = 16 / 10;

        return GridView.builder(
          padding: const EdgeInsets.all(12),
          controller: scrollController,
          primary: false,
          physics: const ClampingScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: tileAspectRatio,
          ),
          itemCount: tiles.length,
          itemBuilder: (context, index) {
            final tile = tiles[index];
            return KeyedSubtree(
              key: ValueKey('mosaic_tile_${tile.cameraId}'),
              child: _buildCard(context, tile),
            );
          },
        );
      },
    );
  }

  Widget _buildCard(BuildContext context, CameraMosaicTileData tile) {
    return Card(
      color: const Color(0xFF222222),
      clipBehavior: Clip.antiAlias,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: tile.isFocused ? Colors.blueAccent : Colors.white12,
          width: tile.isFocused ? 1.4 : 1,
        ),
      ),
      child: InkWell(
        onTap: () => onSelect(tile.cameraId),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Container(color: const Color(0xFF1A1A1A)),
            if (tile.httpVideoController != null)
              Video(
                key: ValueKey(
                  'mosaic_http_${tile.cameraId}_${identityHashCode(tile.httpVideoController)}',
                ),
                controller: tile.httpVideoController!,
                controls: null,
                fit: BoxFit.contain,
              )
            else if (tile.isPlaying && tile.renderer != null)
              RTCVideoView(
                key: ValueKey(
                  'mosaic_webrtc_${tile.cameraId}_${identityHashCode(tile.renderer)}',
                ),
                tile.renderer!,
                objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
              )
            else
              placeholderBuilder(tile),
            if (tile.isLoading)
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xCC000000), Colors.transparent],
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tile.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if ((tile.error ?? '').isNotEmpty)
              Positioned(
                left: 8,
                right: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    tile.error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 11),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
