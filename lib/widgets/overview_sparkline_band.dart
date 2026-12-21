import 'dart:math';
import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';

import '../models/skin_theme.dart';
import '../providers/taskman_provider.dart';

/// Argus-inspired 5-card live overview sparkline band (CPU, Memory, Disk, Network, GPU).
class OverviewSparklineBand extends StatelessWidget {
  const OverviewSparklineBand({super.key});

  // Argus colorblind-safe semantic palette
  static const Color cpuCyan = Color(0xFF38BDF8);
  static const Color memPurple = Color(0xFFA78BFA);
  static const Color diskAmber = Color(0xFFF59E0B);
  static const Color netGreen = Color(0xFF34D399);
  static const Color gpuRose = Color(0xFFFB7185);

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TaskManProvider>();
    final skin = provider.currentSkin;
    final metrics = provider.latestMetrics;
    final thermals = metrics?.thermals;
    final activeGpu = provider.activeGpuAdapter;

    final cpuPct = metrics?.cpuPercent ?? 0.0;
    final cpuGhz = thermals?.cpuCurrentClockGhz ?? 0.0;
    final cpuTemp = thermals?.cpuTemperature ?? 0.0;

    final memPct = metrics?.memoryPercent ?? 0.0;
    final usedGb = (metrics?.usedMemoryBytes ?? 0) / (1024 * 1024 * 1024);
    final totalGb = (metrics?.totalMemoryBytes ?? 1) / (1024 * 1024 * 1024);

    final diskMBs = metrics?.diskUsageMBs ?? 0.0;
    final diskPct = metrics?.diskPercent ?? 0.0;

    final netKbps = metrics?.networkUsageKbps ?? 0.0;
    final netMbps = netKbps / 1000.0;

    final gpuPct = activeGpu?.gpuUtilizationPercent ?? thermals?.gpuUtilization ?? 0.0;
    final gpuTemp = thermals?.gpuTemperature ?? 0.0;
    final gpuWatts = thermals?.gpuPowerWatts ?? 0.0;

    return Container(
      height: 82,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: skin.windowBackground,
        border: Border(bottom: BorderSide(color: skin.tileStroke)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _OverviewCard(
              title: 'CPU',
              accent: cpuCyan,
              topRightLabel: '100%',
              primaryValue: '${cpuPct.round()}',
              primaryUnit: '%',
              subtitle: '${cpuGhz.toStringAsFixed(2)} GHz · ${cpuTemp.toStringAsFixed(0)}°C',
              history: provider.cpuHistory,
              maxY: 100.0,
              skin: skin,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _OverviewCard(
              title: 'Memory',
              accent: memPurple,
              topRightLabel: '${totalGb.toStringAsFixed(0)} GB',
              primaryValue: usedGb.toStringAsFixed(1),
              primaryUnit: ' / ${totalGb.toStringAsFixed(0)} GB',
              subtitle: '${memPct.round()}% in use',
              history: provider.memoryHistory,
              maxY: 100.0,
              skin: skin,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _OverviewCard(
              title: 'Disk',
              accent: diskAmber,
              topRightLabel: '100 MB/s',
              primaryValue: diskMBs.toStringAsFixed(1),
              primaryUnit: ' MB/s',
              subtitle: 'Active ${diskPct.round()}%',
              history: provider.diskHistory,
              maxY: max(20.0, provider.diskHistory.fold<double>(20.0, max)),
              skin: skin,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _OverviewCard(
              title: 'Network',
              accent: netGreen,
              topRightLabel: 'Mbps',
              primaryValue: netMbps.toStringAsFixed(1),
              primaryUnit: ' Mbps',
              subtitle: '${netKbps.toStringAsFixed(0)} KB/s total',
              history: provider.networkHistory,
              maxY: max(500.0, provider.networkHistory.fold<double>(500.0, max)),
              skin: skin,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _OverviewCard(
              title: 'GPU',
              accent: gpuRose,
              topRightLabel: '100%',
              primaryValue: '${gpuPct.round()}',
              primaryUnit: '%',
              subtitle: '${gpuTemp.toStringAsFixed(0)}°C · ${gpuWatts.toStringAsFixed(0)} W',
              history: provider.gpuUtilizationHistory,
              maxY: 100.0,
              skin: skin,
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  final String title;
  final Color accent;
  final String topRightLabel;
  final String primaryValue;
  final String primaryUnit;
  final String subtitle;
  final List<double> history;
  final double maxY;
  final SkinTheme skin;

  const _OverviewCard({
    required this.title,
    required this.accent,
    required this.topRightLabel,
    required this.primaryValue,
    required this.primaryUnit,
    required this.subtitle,
    required this.history,
    required this.maxY,
    required this.skin,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: skin.tileBackground,
        borderRadius: BorderRadius.circular(skin.tileCornerRadius),
        border: Border.all(color: skin.tileStroke),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            top: 18,
            child: CustomPaint(
              painter: _SparklinePainter(
                values: history,
                maxY: maxY,
                color: accent,
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: skin.textSecondary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    topRightLabel,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontFamily: 'Consolas',
                      color: skin.textSecondary.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    primaryValue,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'Consolas',
                      color: skin.textPrimary,
                      height: 1.0,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      primaryUnit,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: skin.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  fontFamily: 'Consolas',
                  color: skin.textSecondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Reusable mini sparkline painter (also used in the Processes right-hand Details pane).
class MiniSparklineChart extends StatelessWidget {
  final List<double> values;
  final double maxY;
  final Color color;
  final double height;

  const MiniSparklineChart({
    super.key,
    required this.values,
    required this.maxY,
    required this.color,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _SparklinePainter(values: values, maxY: maxY, color: color),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final double maxY;
  final Color color;

  _SparklinePainter({
    required this.values,
    required this.maxY,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2 || size.width <= 0 || size.height <= 0) return;

    final safeMax = maxY > 0 ? maxY : 1.0;
    final linePath = Path();
    final fillPath = Path();
    final stepX = size.width / (values.length - 1);

    for (int i = 0; i < values.length; i++) {
      final x = i * stepX;
      final norm = (values[i] / safeMax).clamp(0.0, 1.0);
      final y = size.height - (norm * (size.height - 2)) - 1;
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, size.height);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo(size.width, size.height);
    fillPath.close();

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.24), color.withValues(alpha: 0.02)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    final strokePaint = Paint()
      ..color = color.withValues(alpha: 0.85)
      ..strokeWidth = 1.4
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) => true;
}
