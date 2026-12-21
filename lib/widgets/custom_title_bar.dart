import 'package:fluent_ui/fluent_ui.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';
import '../providers/taskman_provider.dart';

class CustomTitleBar extends StatelessWidget {
  const CustomTitleBar({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TaskManProvider>();
    final skin = provider.currentSkin;

    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: skin.headerBackground,
        border: Border(
          bottom: BorderSide(color: skin.headerStroke, width: 1),
        ),
      ),
      child: Row(
        children: [
          Flexible(
            flex: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(width: 10),
                    // App Logo / Icon
                    Icon(
                      FluentIcons.diagnostic_data_bar_tooltip,
                      size: 15,
                      color: skin.textAccent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'TaskMan Ultimate',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: skin.textPrimary,
                        letterSpacing: 0.3,
                      ),
                    ),
                    const SizedBox(width: 10),

                    // Skin selector combo (all available skins)
                    DropDownButton(
                      title: Text(
                        skin.name,
                        style: TextStyle(
                          fontSize: 11,
                          color: skin.textPrimary,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      items: provider.availableSkins.map((s) {
                        return MenuFlyoutItem(
                          text: Text(s.name),
                          leading: Icon(
                            s.id == skin.id ? FluentIcons.check_mark : FluentIcons.color,
                            size: 12,
                          ),
                          onPressed: () {
                            provider.setSkin(s);
                          },
                        );
                      }).toList(),
                    ),

                    const SizedBox(width: 4),

                    // Pause / Resume Toggle Button
                    IconButton(
                      icon: Icon(
                        provider.isPaused ? FluentIcons.play : FluentIcons.pause,
                        size: 12,
                        color: provider.isPaused ? Colors.warningPrimaryColor : skin.textSecondary,
                      ),
                      onPressed: () {
                        provider.togglePause();
                      },
                    ),

                    // Mini HUD Mode Toggle Button
                    IconButton(
                      icon: Tooltip(
                        message: 'Compact Floating Mini HUD Mode',
                        child: Icon(
                          FluentIcons.mini_contract,
                          size: 12,
                          color: skin.textSecondary,
                        ),
                      ),
                      onPressed: () {
                        provider.toggleMiniHudMode();
                      },
                    ),

                    // Run New Task Button (Argus feature)
                    IconButton(
                      icon: Tooltip(
                        message: 'Run New Task...',
                        child: Icon(
                          FluentIcons.command_prompt,
                          size: 12,
                          color: skin.textSecondary,
                        ),
                      ),
                      onPressed: () => _showRunNewTaskDialog(context, provider),
                    ),

                    // Restart Windows Explorer Button (Argus feature)
                    IconButton(
                      icon: Tooltip(
                        message: 'Restart Windows Explorer',
                        child: Icon(
                          FluentIcons.refresh,
                          size: 12,
                          color: skin.textSecondary,
                        ),
                      ),
                      onPressed: () async {
                        final ok = await provider.restartWindowsExplorer();
                        if (context.mounted) {
                          displayInfoBar(
                            context,
                            builder: (ctx, close) => InfoBar(
                              title: Text(ok ? 'Explorer Restarted' : 'Restart Failed'),
                              content: Text(ok ? 'Windows Explorer shell restarted cleanly.' : 'Could not restart explorer.exe.'),
                              severity: ok ? InfoBarSeverity.success : InfoBarSeverity.warning,
                              onClose: close,
                            ),
                          );
                        }
                      },
                    ),

                    // Top / Side Navigation Toggle
                    IconButton(
                      icon: Tooltip(
                        message: provider.useTopNavigation ? 'Switch to Side Navigation' : 'Switch to Top Tab Navigation',
                        child: Icon(
                          provider.useTopNavigation ? FluentIcons.dock_left : FluentIcons.page_header,
                          size: 12,
                          color: provider.useTopNavigation ? skin.textAccent : skin.textSecondary,
                        ),
                      ),
                      onPressed: () => provider.toggleTopNavigation(),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Drag area
          const Expanded(
            child: DragToMoveArea(
              child: SizedBox.expand(),
            ),
          ),

          // Always-on-Top Pin Button (Argus title bar pin)
          IconButton(
            icon: Tooltip(
              message: provider.isAlwaysOnTop ? 'Unpin Window (Always on Top: ON)' : 'Pin Window Always on Top',
              child: Icon(
                provider.isAlwaysOnTop ? FluentIcons.pinned : FluentIcons.pin,
                size: 12,
                color: provider.isAlwaysOnTop ? skin.textAccent : skin.textSecondary,
              ),
            ),
            onPressed: () => provider.toggleAlwaysOnTop(),
          ),

          // Window Controls
          WindowCaptionButton.minimize(
            brightness: Brightness.dark,
            onPressed: () async => await windowManager.minimize(),
          ),
          WindowCaptionButton.maximize(
            brightness: Brightness.dark,
            onPressed: () async {
              if (await windowManager.isMaximized()) {
                await windowManager.unmaximize();
              } else {
                await windowManager.maximize();
              }
            },
          ),
          WindowCaptionButton.close(
            brightness: Brightness.dark,
            onPressed: () async => await windowManager.close(),
          ),
        ],
      ),
    );
  }

  void _showRunNewTaskDialog(BuildContext context, TaskManProvider provider) {
    final controller = TextEditingController();
    bool runAsAdmin = false;
    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setState) => ContentDialog(
          title: const Text('Run New Task'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Enter the name of a program, folder, document, or command to open:'),
              const SizedBox(height: 10),
              TextBox(
                controller: controller,
                placeholder: 'e.g. cmd, powershell, notepad, msconfig',
                autofocus: true,
              ),
              const SizedBox(height: 10),
              Checkbox(
                checked: runAsAdmin,
                onChanged: (v) => setState(() => runAsAdmin = v ?? false),
                content: const Text('Create this task with Administrator privileges (UAC)'),
              ),
            ],
          ),
          actions: [
            Button(
              onPressed: () => Navigator.pop(dialogCtx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final cmd = controller.text.trim();
                Navigator.pop(dialogCtx);
                if (cmd.isNotEmpty) {
                  await provider.runNewTask(cmd, asAdmin: runAsAdmin);
                }
              },
              child: const Text('Run'),
            ),
          ],
        ),
      ),
    );
  }
}
