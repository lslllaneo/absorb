import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../widgets/adaptive_modal.dart';
import '../widgets/overlay_toast.dart';
import '../widgets/tints.dart';
import 'intro_outro_skipper.dart';

/// Per-book/album Intro & Outro skip configuration modal.
///
/// Styled to match Absorb's native sheets (adaptive bottom sheet on mobile,
/// centered rounded modal on desktop, accent-tinted surfaces, stepper + direct
/// numeric input + quick preset chips).
class SkipIntroOutroDialog extends StatefulWidget {
  final String itemId;
  final String? title;
  final Color? accent;

  const SkipIntroOutroDialog({
    super.key,
    required this.itemId,
    this.title,
    this.accent,
  });

  static String menuLabel(BuildContext context) {
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    return isZh ? '跳过片头/片尾' : 'Skip Intro / Outro';
  }

  static Future<void> show(
    BuildContext context, {
    required String itemId,
    String? title,
    Color? accent,
  }) {
    return showAdaptiveActionMenu<void>(
      context: context,
      desktopWidth: 440,
      desktopScrollWrap: false,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SkipIntroOutroDialog(
        itemId: itemId,
        title: title,
        accent: accent,
      ),
    );
  }

  @override
  State<SkipIntroOutroDialog> createState() => _SkipIntroOutroDialogState();
}

class _SkipIntroOutroDialogState extends State<SkipIntroOutroDialog> {
  static const List<int> _presets = [0, 10, 15, 30, 45, 60];
  static const int _maxSeconds = 3600;

  late final TextEditingController _introController;
  late final TextEditingController _outroController;

  int _introSec = 0;
  int _outroSec = 0;
  bool _hasSavedConfig = false;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _introController = TextEditingController(text: '0');
    _outroController = TextEditingController(text: '0');
    _load();
  }

  @override
  void dispose() {
    _introController.dispose();
    _outroController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final saved = await IntroOutroSkipper.getConfig(widget.itemId);
    if (!mounted) return;
    setState(() {
      _introSec = saved?.introSeconds ?? 0;
      _outroSec = saved?.outroSeconds ?? 0;
      _hasSavedConfig = saved != null && saved.isActive;
      _introController.text = '$_introSec';
      _outroController.text = '$_outroSec';
      _loading = false;
    });
  }

  void _setIntro(int value) {
    final clamped = value.clamp(0, _maxSeconds);
    HapticFeedback.selectionClick();
    setState(() {
      _introSec = clamped;
      _syncController(_introController, clamped);
    });
  }

  void _setOutro(int value) {
    final clamped = value.clamp(0, _maxSeconds);
    HapticFeedback.selectionClick();
    setState(() {
      _outroSec = clamped;
      _syncController(_outroController, clamped);
    });
  }

  void _syncController(TextEditingController controller, int value) {
    final text = '$value';
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _onIntroTextChanged(String raw) {
    final parsed = int.tryParse(raw.trim()) ?? 0;
    final clamped = parsed.clamp(0, _maxSeconds);
    setState(() => _introSec = clamped);
    if (parsed > _maxSeconds) {
      _syncController(_introController, clamped);
    }
  }

  void _onOutroTextChanged(String raw) {
    final parsed = int.tryParse(raw.trim()) ?? 0;
    final clamped = parsed.clamp(0, _maxSeconds);
    setState(() => _outroSec = clamped);
    if (parsed > _maxSeconds) {
      _syncController(_outroController, clamped);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final config = IntroOutroConfig(
      introSeconds: _introSec,
      outroSeconds: _outroSec,
    );
    await IntroOutroSkipper.saveConfig(widget.itemId, config);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    final isZh = _isZh(context);
    final msg = config.isActive
        ? (isZh
            ? '已保存：片头 ${_formatSec(_introSec)} / 片尾 ${_formatSec(_outroSec)}'
            : 'Saved: Intro ${_formatSec(_introSec)} / Outro ${_formatSec(_outroSec)}')
        : (isZh ? '已清除片头/片尾跳过设置' : 'Intro / Outro skip cleared');
    showOverlayToast(
      context,
      msg,
      icon: config.isActive
          ? Icons.fast_forward_rounded
          : Icons.layers_clear_rounded,
    );
    Navigator.of(context).pop();
  }

  Future<void> _clear() async {
    if (_saving) return;
    setState(() => _saving = true);
    await IntroOutroSkipper.clearConfig(widget.itemId);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    final isZh = _isZh(context);
    showOverlayToast(
      context,
      isZh ? '已清除片头/片尾跳过设置' : 'Intro / Outro skip cleared',
      icon: Icons.layers_clear_rounded,
    );
    Navigator.of(context).pop();
  }

  bool _isZh(BuildContext context) =>
      Localizations.localeOf(context).languageCode == 'zh';

  String _formatSec(int seconds) {
    if (seconds <= 0) return '0s';
    final mins = seconds ~/ 60;
    final rem = seconds % 60;
    if (mins == 0) return '${rem}s';
    if (rem == 0) return '${mins}m';
    return '${mins}m ${rem}s';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final accent = widget.accent ?? cs.primary;
    final onAccent = ThemeData.estimateBrightnessForColor(accent) ==
            Brightness.dark
        ? Colors.white
        : Colors.black;
    final isZh = _isZh(context);
    final isDesktop = ModalSurface.isDesktopOf(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final navBarPad = isDesktop ? 0.0 : MediaQuery.viewPaddingOf(context).bottom;
    final hasAnyValue = _introSec > 0 || _outroSec > 0;
    final canClear = !_loading && (_hasSavedConfig || hasAnyValue);

    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).bottomSheetTheme.backgroundColor ?? cs.surface,
        borderRadius: isDesktop
            ? BorderRadius.circular(24)
            : const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(
          top: BorderSide(
            color: cs.outlineVariant.withValues(alpha: 0.2),
            width: 1,
          ),
        ),
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          isDesktop ? 20 : 12,
          20,
          20 + navBarPad + bottomInset,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isDesktop) ...[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: cs.onSurface.withValues(alpha: 0.24),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            _buildHeader(cs, tt, accent, isZh, hasAnyValue),
            const SizedBox(height: 16),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 36),
                child: Center(
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  ),
                ),
              )
            else ...[
              _buildSectionCard(
                cs: cs,
                tt: tt,
                accent: accent,
                icon: Icons.skip_next_rounded,
                title: isZh ? '跳过片头 (秒)' : 'Skip Intro (sec)',
                value: _introSec,
                controller: _introController,
                onValueChanged: _setIntro,
                onTextChanged: _onIntroTextChanged,
              ),
              const SizedBox(height: 12),
              _buildSectionCard(
                cs: cs,
                tt: tt,
                accent: accent,
                icon: Icons.fast_forward_rounded,
                title: isZh ? '跳过片尾 (秒)' : 'Skip Outro (sec)',
                value: _outroSec,
                controller: _outroController,
                onValueChanged: _setOutro,
                onTextChanged: _onOutroTextChanged,
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      isZh
                          ? '仅对当前书籍/专辑生效；若章节时长不大于片头与片尾之和，将自动忽略跳过。'
                          : 'Applies per book/album. Chapters shorter than intro + outro are never skipped.',
                      style: tt.bodySmall?.copyWith(
                        fontSize: 11.5,
                        height: 1.35,
                        color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _buildActions(
                cs: cs,
                accent: accent,
                onAccent: onAccent,
                isZh: isZh,
                canClear: canClear,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(
    ColorScheme cs,
    TextTheme tt,
    Color accent,
    bool isZh,
    bool hasAnyValue,
  ) {
    final statusText = hasAnyValue
        ? '${_formatSec(_introSec)} / ${_formatSec(_outroSec)}'
        : (isZh ? '未启用' : 'Off');

    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: hasAnyValue
                ? accent.withValues(alpha: Tints.soft)
                : cs.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: hasAnyValue
                  ? accent.withValues(alpha: 0.3)
                  : cs.onSurface.withValues(alpha: 0.08),
            ),
          ),
          child: Icon(
            Icons.fast_forward_rounded,
            size: 20,
            color: hasAnyValue ? accent : cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isZh ? '跳过片头 / 片尾' : 'Skip Intro / Outro',
                style: tt.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
              ),
              if (widget.title != null && widget.title!.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  widget.title!.trim(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: hasAnyValue
                ? accent.withValues(alpha: Tints.soft)
                : cs.onSurface.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: hasAnyValue
                  ? accent.withValues(alpha: 0.35)
                  : cs.onSurface.withValues(alpha: 0.08),
            ),
          ),
          child: Text(
            statusText,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: hasAnyValue ? accent : cs.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionCard({
    required ColorScheme cs,
    required TextTheme tt,
    required Color accent,
    required IconData icon,
    required String title,
    required int value,
    required TextEditingController controller,
    required ValueChanged<int> onValueChanged,
    required ValueChanged<String> onTextChanged,
  }) {
    final active = value > 0;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cs.onSurface.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: active
              ? accent.withValues(alpha: 0.32)
              : cs.onSurface.withValues(alpha: 0.09),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: active ? accent : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: tt.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
              ),
              Text(
                _formatSec(value),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: active
                      ? accent
                      : cs.onSurfaceVariant.withValues(alpha: 0.55),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              _stepButton(
                cs: cs,
                label: '-5',
                enabled: value > 0,
                onTap: () => onValueChanged(value - 5),
              ),
              const SizedBox(width: 6),
              _stepButton(
                cs: cs,
                label: '-1',
                enabled: value > 0,
                onTap: () => onValueChanged(value - 1),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 40,
                  child: TextField(
                    controller: controller,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    onChanged: onTextChanged,
                    onTap: () {
                      controller.selection = TextSelection(
                        baseOffset: 0,
                        extentOffset: controller.text.length,
                      );
                    },
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: cs.onSurface.withValues(alpha: 0.06),
                      suffixText: 's',
                      suffixStyle: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: cs.onSurface.withValues(alpha: 0.1),
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: cs.onSurface.withValues(alpha: 0.1),
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(
                          color: accent.withValues(alpha: 0.7),
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _stepButton(
                cs: cs,
                label: '+1',
                enabled: value < _maxSeconds,
                onTap: () => onValueChanged(value + 1),
              ),
              const SizedBox(width: 6),
              _stepButton(
                cs: cs,
                label: '+5',
                enabled: value < _maxSeconds,
                onTap: () => onValueChanged(value + 5),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final preset in _presets)
                _presetChip(
                  cs: cs,
                  accent: accent,
                  label: preset == 0 ? '0s' : '${preset}s',
                  active: value == preset,
                  onTap: () => onValueChanged(preset),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepButton({
    required ColorScheme cs,
    required String label,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Material(
      color: cs.onSurface.withValues(alpha: enabled ? 0.07 : 0.03),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: cs.onSurface.withValues(alpha: enabled ? 0.1 : 0.05),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: enabled
                  ? cs.onSurface.withValues(alpha: 0.85)
                  : cs.onSurface.withValues(alpha: 0.25),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }

  Widget _presetChip({
    required ColorScheme cs,
    required Color accent,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
        decoration: BoxDecoration(
          color: active
              ? accent.withValues(alpha: Tints.strong)
              : cs.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active
                ? accent.withValues(alpha: 0.45)
                : cs.onSurface.withValues(alpha: 0.1),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
            color: active ? accent : cs.onSurfaceVariant,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  Widget _buildActions({
    required ColorScheme cs,
    required Color accent,
    required Color onAccent,
    required bool isZh,
    required bool canClear,
  }) {
    return Row(
      children: [
        TextButton.icon(
          onPressed: canClear && !_saving ? _clear : null,
          icon: Icon(
            Icons.delete_outline_rounded,
            size: 17,
            color: canClear
                ? cs.error
                : cs.onSurface.withValues(alpha: 0.25),
          ),
          label: Text(
            isZh ? '清除' : 'Clear',
            style: TextStyle(
              color: canClear
                  ? cs.error
                  : cs.onSurface.withValues(alpha: 0.25),
            ),
          ),
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const Spacer(),
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          style: OutlinedButton.styleFrom(
            foregroundColor: cs.onSurfaceVariant,
            side: BorderSide(color: cs.onSurface.withValues(alpha: 0.14)),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(isZh ? '取消' : 'Cancel'),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _saving ? null : _save,
          style: FilledButton.styleFrom(
            backgroundColor: accent,
            foregroundColor: onAccent,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            isZh ? '保存' : 'Save',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
