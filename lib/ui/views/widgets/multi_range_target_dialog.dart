import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import '../../../core/app_theme.dart';
import '../../../core/constants.dart';

/// Multi-Range Target Builder Dialog matching `MULTI_RANGE_SCAN_SPECIFICATION.md`.
///
/// Allows building, validating, and deduplicating multiple IPv4 CIDR/range/host
/// targets in one pass, with live host counting, truncation/error banners,
/// quick `/16` helper chips, and optional saved profiles.
class MultiRangeTargetDialog extends StatefulWidget {
  final String initialTarget;
  final String? localHostIp;
  final int maxHosts;
  final Map<String, String> savedProfiles;
  final void Function(String name, String targetSpec)? onSaveProfile;
  final void Function(String name)? onDeleteProfile;

  const MultiRangeTargetDialog({
    super.key,
    required this.initialTarget,
    this.localHostIp,
    this.maxHosts = AppConstants.maxSweepHosts,
    this.savedProfiles = const {},
    this.onSaveProfile,
    this.onDeleteProfile,
  });

  static Future<String?> show(
    BuildContext context, {
    required String initialTarget,
    String? localHostIp,
    int maxHosts = AppConstants.maxSweepHosts,
    Map<String, String> savedProfiles = const {},
    void Function(String name, String targetSpec)? onSaveProfile,
    void Function(String name)? onDeleteProfile,
  }) {
    return showDialog<String>(
      context: context,
      builder: (_) => MultiRangeTargetDialog(
        initialTarget: initialTarget,
        localHostIp: localHostIp,
        maxHosts: maxHosts,
        savedProfiles: savedProfiles,
        onSaveProfile: onSaveProfile,
        onDeleteProfile: onDeleteProfile,
      ),
    );
  }

  @override
  State<MultiRangeTargetDialog> createState() => _MultiRangeTargetDialogState();
}

class _MultiRangeTargetDialogState extends State<MultiRangeTargetDialog> {
  final TextEditingController _addController = TextEditingController();
  final TextEditingController _profileNameController = TextEditingController();
  final List<String> _tokens = [];
  List<String> _pendingInvalidTokens = const [];
  late Map<String, String> _profiles;

  @override
  void initState() {
    super.initState();
    _profiles = Map<String, String>.from(widget.savedProfiles);
    if (widget.initialTarget.trim().isNotEmpty) {
      final parsed = TargetRangeParser.parse(
        widget.initialTarget,
        maxHosts: widget.maxHosts,
      );
      for (final seg in parsed.segments) {
        if (!_tokens.contains(seg.normalized)) {
          _tokens.add(seg.normalized);
        }
      }
      _pendingInvalidTokens = parsed.invalidTokens;
    }
  }

  @override
  void dispose() {
    _addController.dispose();
    _profileNameController.dispose();
    super.dispose();
  }

  TargetExpansionResult get _currentResult => TargetRangeParser.parse(
        _tokens.join(', '),
        maxHosts: widget.maxHosts,
      );

  void _addFromInput([String? explicitInput]) {
    final raw = (explicitInput ?? _addController.text).trim();
    if (raw.isEmpty) return;

    final parsed = TargetRangeParser.parse(raw, maxHosts: widget.maxHosts);
    setState(() {
      for (final seg in parsed.segments) {
        if (!_tokens.contains(seg.normalized)) {
          _tokens.add(seg.normalized);
        }
      }
      _pendingInvalidTokens = parsed.invalidTokens;
      if (explicitInput == null) {
        if (parsed.invalidTokens.isEmpty) {
          _addController.clear();
        } else {
          _addController.text = parsed.invalidTokens.join(', ');
        }
      }
    });
  }

  void _removeToken(String token) {
    setState(() {
      _tokens.remove(token);
      if (_tokens.isEmpty) {
        _pendingInvalidTokens = const [];
      }
    });
  }

  void _clearAll() {
    setState(() {
      _tokens.clear();
      _pendingInvalidTokens = const [];
      _addController.clear();
    });
  }

  void _saveCurrentProfile() {
    final name = _profileNameController.text.trim();
    final result = _currentResult;
    if (name.isEmpty || result.segments.isEmpty) return;
    final canonical = result.canonicalInput;
    setState(() {
      _profiles[name] = canonical;
      _profileNameController.clear();
    });
    widget.onSaveProfile?.call(name, canonical);
  }

  void _loadProfile(String spec) {
    final parsed = TargetRangeParser.parse(spec, maxHosts: widget.maxHosts);
    setState(() {
      _tokens
        ..clear()
        ..addAll(parsed.segments.map((s) => s.normalized));
      _pendingInvalidTokens = parsed.invalidTokens;
    });
  }

  void _deleteProfile(String name) {
    setState(() {
      _profiles.remove(name);
    });
    widget.onDeleteProfile?.call(name);
  }

  List<String> _buildQuickSlash16Suggestions() {
    final ip = widget.localHostIp?.trim();
    if (ip == null || ip.isEmpty || ip.startsWith('127.')) return const [];
    final parts = ip.split('.');
    if (parts.length != 4) return const [];
    final a = int.tryParse(parts[0]);
    final b = int.tryParse(parts[1]);
    if (a == null || b == null || a < 0 || a > 255 || b < 0 || b > 255) {
      return const [];
    }
    return [
      '$a.$b.0.0/24',
      '$a.$b.1.0/24',
      '$a.$b.10.0/24',
      '$a.$b.50.0/24',
      '$a.$b.100.0/24',
    ];
  }

  static String _formatInt(int value) {
    final str = value.toString();
    final buf = StringBuffer();
    for (var i = 0; i < str.length; i++) {
      final fromRight = str.length - i;
      if (i > 0 && fromRight % 3 == 0) buf.write(',');
      buf.write(str[i]);
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final result = _currentResult;
    final allInvalid = <String>{
      ...result.invalidTokens,
      ..._pendingInvalidTokens,
    }.toList();
    final quickChips = _buildQuickSlash16Suggestions();

    return AlertDialog(
      backgroundColor: AppTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: AppTheme.border),
      ),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppTheme.primaryAccent.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(Icons.playlist_add, color: AppTheme.primaryAccent, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Multi-Range Target Builder',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Text(
                  'Combine CIDR blocks, hyphenated ranges, and single IPs into one sweep',
                  style: TextStyle(fontSize: 10.5, color: AppTheme.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Add range input row
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _addController,
                      onSubmitted: (_) => _addFromInput(),
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: AppTheme.textPrimary,
                      ),
                      decoration: InputDecoration(
                        hintText: 'e.g. 10.101.1.0/25 & 10.101.50.0/24 or 10.101.1.1-50',
                        hintStyle: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                        fillColor: AppTheme.inputFill,
                        filled: true,
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _addFromInput,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primaryAccent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                    ),
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Add', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),

              // 2. Quick /16 Helper Chips
              if (quickChips.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  'Quick Local /16 Slices:',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: quickChips.map((cidr) {
                    final alreadyAdded = _tokens.contains(cidr);
                    return ActionChip(
                      label: Text(
                        '+ $cidr',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontFamily: 'monospace',
                          color: alreadyAdded ? AppTheme.textMuted : AppTheme.primaryAccent,
                        ),
                      ),
                      backgroundColor: AppTheme.surfaceHigh,
                      side: BorderSide(
                        color: alreadyAdded
                            ? AppTheme.border
                            : AppTheme.primaryAccent.withValues(alpha: 0.4),
                      ),
                      visualDensity: VisualDensity.compact,
                      onPressed: alreadyAdded ? null : () => _addFromInput(cidr),
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 12),

              // 3. Active Range Chips
              Text(
                'Active Target Ranges (${result.segments.length}):',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(minHeight: 56, maxHeight: 160),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceHigh,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: AppTheme.border),
                ),
                child: result.segments.isEmpty
                    ? Center(
                        child: Text(
                          'No ranges added yet. Enter a CIDR, IP range, or click a quick slice above.',
                          style: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                        ),
                      )
                    : SingleChildScrollView(
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: result.segments.map((seg) {
                            return InputChip(
                              label: Text(
                                '${seg.normalized} • ${_formatInt(seg.hostCount)} ${seg.hostCount == 1 ? 'host' : 'hosts'}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontFamily: 'monospace',
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              backgroundColor: AppTheme.surface,
                              side: BorderSide(color: AppTheme.borderSubtle),
                              deleteIcon: Icon(Icons.close, size: 14, color: AppTheme.textSecondary),
                              onDeleted: () => _removeToken(seg.normalized),
                              visualDensity: VisualDensity.compact,
                            );
                          }).toList(),
                        ),
                      ),
              ),

              const SizedBox(height: 10),

              // 4. Live Host Counter & Truncation Banner
              if (result.hosts.isNotEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: (result.wasTruncated ? AppTheme.warning : AppTheme.success)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: (result.wasTruncated ? AppTheme.warning : AppTheme.success)
                          .withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        result.wasTruncated ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                        size: 16,
                        color: result.wasTruncated ? AppTheme.warning : AppTheme.success,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          result.wasTruncated
                              ? 'Capped at ${_formatInt(widget.maxHosts)} of ${_formatInt(result.totalUncappedCount)} hosts — narrow ranges to avoid skipped IPs'
                              : 'Total: ${_formatInt(result.hosts.length)} unique ${result.hosts.length == 1 ? 'host' : 'hosts'} (max ${_formatInt(widget.maxHosts)})',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: result.wasTruncated ? AppTheme.warning : AppTheme.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

              // 5. Invalid Tokens Error Banner
              if (allInvalid.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: AppTheme.error.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppTheme.error.withValues(alpha: 0.5)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 16, color: AppTheme.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Unrecognized token(s): ${allInvalid.join(', ')}',
                          style: TextStyle(fontSize: 11, color: AppTheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // 6. Saved Multi-Range Profiles (Optional Local Persistence)
              if (widget.onSaveProfile != null || _profiles.isNotEmpty) ...[
                const SizedBox(height: 14),
                Divider(color: AppTheme.border),
                const SizedBox(height: 8),
                Text(
                  'Saved Target Profiles:',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                ),
                const SizedBox(height: 6),
                if (widget.onSaveProfile != null)
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _profileNameController,
                          onSubmitted: (_) => _saveCurrentProfile(),
                          style: TextStyle(fontSize: 11.5, color: AppTheme.textPrimary),
                          decoration: InputDecoration(
                            hintText: 'Save current ranges as profile (e.g. Main Stage /16)...',
                            hintStyle: TextStyle(fontSize: 11, color: AppTheme.textMuted),
                            fillColor: AppTheme.inputFill,
                            filled: true,
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: result.segments.isEmpty ? null : _saveCurrentProfile,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.textPrimary,
                          side: BorderSide(color: AppTheme.borderSubtle),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                        icon: const Icon(Icons.bookmark_add_outlined, size: 14),
                        label: const Text('Save', style: TextStyle(fontSize: 11.5)),
                      ),
                    ],
                  ),
                if (_profiles.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _profiles.entries.map((entry) {
                      return Tooltip(
                        message: entry.value,
                        child: InputChip(
                          avatar: Icon(Icons.bookmarks_outlined, size: 13, color: AppTheme.info),
                          label: Text(
                            entry.key,
                            style: TextStyle(fontSize: 11, color: AppTheme.textPrimary),
                          ),
                          backgroundColor: AppTheme.surfaceHigh,
                          side: BorderSide(color: AppTheme.borderSubtle),
                          onPressed: () => _loadProfile(entry.value),
                          onDeleted: widget.onDeleteProfile != null
                              ? () => _deleteProfile(entry.key)
                              : null,
                          deleteIcon: Icon(Icons.close, size: 13, color: AppTheme.textMuted),
                          visualDensity: VisualDensity.compact,
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _tokens.isEmpty ? null : _clearAll,
          child: Text('Clear All', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel', style: TextStyle(color: AppTheme.textSecondary, fontSize: 12)),
        ),
        FilledButton(
          onPressed: result.hosts.isEmpty
              ? null
              : () => Navigator.of(context).pop(result.canonicalInput),
          style: FilledButton.styleFrom(
            backgroundColor: AppTheme.primaryAccent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          child: const Text('Apply Target', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}
