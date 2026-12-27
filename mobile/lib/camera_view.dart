import 'package:material_ui/material_ui.dart';

import 'format.dart';
import 'relay.dart';
import 'theme.dart';

/// The camera picture with the printer's state and the AI's verdict on top of it. Pinch to zoom.
class CameraView extends StatelessWidget {
  const CameraView({super.key, required this.relay});

  final RelayConnection relay;

  @override
  Widget build(BuildContext context) {
    final state = relay.state;
    final picture = relay.picture;
    final (printer, printerTone) = state == null ? ('Bağlanıyor…', Tone.info) : describePrinter(state);
    final ai = state?.isOnline == true && state?.status != null ? describeAi(state!.status!.ai) : null;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (picture != null)
            InteractiveViewer(
              maxScale: 6,
              child: Opacity(
                opacity: relay.isLive ? 1 : 0.45,
                child: Image.memory(picture, gaplessPlayback: true, fit: BoxFit.contain, semanticLabel: 'Kamera görüntüsü', errorBuilder: (_, _, _) => const SizedBox()),
              ),
            )
          else
            const Center(child: Icon(Icons.videocam_outlined, size: 40, color: Tone.neutral)),
          Positioned(
            left: 10,
            right: 10,
            top: 10,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: CameraBadge(text: printer, tone: printerTone),
                  ),
                ),
                const SizedBox(width: 8),
                CameraBadge(text: relay.isLive ? 'CANLI' : 'Görüntü bekleniyor', tone: relay.isLive ? Tone.critical : Tone.neutral),
              ],
            ),
          ),
          if (ai != null)
            Positioned(
              left: 10,
              right: 10,
              bottom: 10,
              child: Align(
                alignment: Alignment.centerLeft,
                child: CameraBadge(text: ai.$1, tone: ai.$2, icon: Icons.auto_awesome),
              ),
            ),
        ],
      ),
    );
  }
}

class CameraBadge extends StatelessWidget {
  const CameraBadge({super.key, required this.text, required this.tone, this.icon});

  final String text;
  final Color tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: const Color(0xB3000000), borderRadius: BorderRadius.circular(20)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon ?? Icons.circle, size: icon == null ? 9 : 14, color: tone),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
            ),
          ),
        ],
      ),
    ),
  );
}
