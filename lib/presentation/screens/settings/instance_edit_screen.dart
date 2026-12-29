import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/extensions/context_extensions.dart';
import '../../../core/network/api_error.dart';
import '../../../core/services/jellyfin_connect_setup_service.dart';
import '../../../core/services/logger_service.dart';
import '../../../core/utils/sensitive_data_redactor.dart';
import '../../../data/api/api.dart';
import '../../../domain/models/models.dart';
import '../../l10n/labels.dart';
import '../../providers/instances_provider.dart';
import '../../providers/jellyfin_session_state_provider.dart';
import '../../shared/widgets/operation_progress_dialog.dart';
import '../../tour/app_tour_keys.dart';
import '../../widgets/app_alert_dialog.dart';

/// Screen for creating, editing, and deleting Radarr/Sonarr/qBittorrent/
/// Jellyfin instances.
class InstanceEditScreen extends ConsumerStatefulWidget {
  final String? instanceId;

  /// Optional type to pre-select when adding a new instance.
  ///
  /// Ignored when [instanceId] is provided (edit mode).
  final InstanceType? initialType;

  const InstanceEditScreen({super.key, this.instanceId, this.initialType});

  @override
  ConsumerState<InstanceEditScreen> createState() => _InstanceEditScreenState();
}

enum _InstanceProgress {
  authenticating,
  validating,
  saving,
  connectors,
  revokeKey,
  signOut,
  removing,
}

class _InstanceEditScreenState extends ConsumerState<InstanceEditScreen> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _nameController;
  late TextEditingController _urlController;
  late TextEditingController _alternativeUrlController;
  late TextEditingController _apiKeyController;
  InstanceType _type = InstanceType.radarr;
  bool _slowMode = false;
  bool _isTesting = false;
  _InstanceProgress? _progress;
  bool _isSaving = false;
  bool _isDeleting = false;
  bool _isConfiguringConnect = false;
  bool _obscureApiKey = true;
  bool _testSuccess = false;
  int _operationGeneration = 0;
  String? _testMessage;
  List<InstanceHeader> _headers = [];

  /// Whether the form fields have already been populated from an existing
  /// instance. Guards against overwriting user edits when the provider emits
  /// again after the initial load (e.g. resolved URL refresh).
  bool _initialized = false;

  /// Set when the provider finished loading but the requested [instanceId]
  /// was not present, so the UI can show an explicit error instead of a
  /// silently empty edit form.
  bool _notFound = false;

  /// Stored Jellyfin session of the instance being edited, kept so saving
  /// without new credentials preserves the sign-in.
  InstanceUserSession? _existingSession;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _urlController = TextEditingController();
    _alternativeUrlController = TextEditingController();
    _apiKeyController = TextEditingController();

    if (widget.instanceId == null && widget.initialType != null) {
      _type = widget.initialType!;
    }
    if (widget.instanceId == null) {
      final draft = ref.read(instanceEditDraftProvider);
      _nameController.text = draft.name;
      _urlController.text = draft.url;
      _alternativeUrlController.text = draft.alternativeUrl;
      _apiKeyController.text = draft.apiKey;
      if (widget.initialType == null && draft.type != null) {
        _type = draft.type!;
      }
      _headers = List<InstanceHeader>.from(draft.headers);
      _nameController.addListener(_saveDraft);
      _urlController.addListener(_saveDraft);
      _alternativeUrlController.addListener(_saveDraft);
      _apiKeyController.addListener(_saveDraft);
    }
  }

  @override
  void didUpdateWidget(covariant InstanceEditScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instanceId == widget.instanceId &&
        oldWidget.initialType == widget.initialType) {
      return;
    }

    _operationGeneration++;
    _resetForm();
  }

  @override
  void dispose() {
    _operationGeneration++;
    _nameController.dispose();
    _urlController.dispose();
    _alternativeUrlController.dispose();
    _apiKeyController.dispose();
    super.dispose();
  }

  void _populateFromInstance(Instance existing) {
    _nameController.text = existing.label;
    _urlController.text = existing.url;
    _alternativeUrlController.text = existing.alternativeUrl ?? '';
    _apiKeyController.text = existing.apiKey;
    _type = existing.type;
    _slowMode = existing.mode == InstanceMode.slow;
    _headers = List.from(existing.headers);
    _existingSession = existing.userSession;
    _initialized = true;
    _notFound = false;
  }

  void _resetForm() {
    _nameController.clear();
    _urlController.clear();
    _alternativeUrlController.clear();
    _apiKeyController.clear();
    _type = widget.instanceId == null && widget.initialType != null
        ? widget.initialType!
        : InstanceType.radarr;
    _slowMode = false;
    _isTesting = false;
    _progress = null;
    _isSaving = false;
    _isDeleting = false;
    _isConfiguringConnect = false;
    _testSuccess = false;
    _testMessage = null;
    _headers = [];
    _existingSession = null;
    _initialized = false;
    _notFound = false;
  }

  Future<void> _testConnection() async {
    if (_isBusy || !_formKey.currentState!.validate()) return;
    final operationGeneration = ++_operationGeneration;

    setState(() {
      _isTesting = true;
      _progress = _type == InstanceType.qbittorrent
          ? _InstanceProgress.authenticating
          : _InstanceProgress.validating;
      _testMessage = null;
      _testSuccess = false;
    });

    final tempInstance = _formInstance;

    try {
      if (_type == InstanceType.qbittorrent) {
        final testService = QBittorrentService(tempInstance);
        await testService.authenticate();
        _reportProgress(operationGeneration, _InstanceProgress.validating);
        final torrents = await testService.getTorrents();

        final authLabel = _authModeLabel(tempInstance);
        if (!mounted || operationGeneration != _operationGeneration) return;

        setState(() {
          _testSuccess = true;
          _testMessage = context.l10n.instanceTestSuccessQbittorrent(
            authLabel,
            torrents.length,
          );
        });
      } else {
        final validatedInstance = await ref
            .read(instancesProvider.notifier)
            .validateInstance(tempInstance);
        if (!mounted || operationGeneration != _operationGeneration) return;

        setState(() {
          _testSuccess = true;
          _testMessage = context.l10n.instanceTestSuccessArr(
            '${validatedInstance.version}',
            '${validatedInstance.name}',
            validatedInstance.tags.length,
          );
        });
      }
    } catch (e) {
      _markSessionExpiredIfRejected(e);
      if (!mounted || operationGeneration != _operationGeneration) return;
      setState(() {
        _testSuccess = false;
        _testMessage = context.l10n.commonErrorWithDetails(_describeError(e));
      });
    } finally {
      if (mounted && operationGeneration == _operationGeneration) {
        setState(() {
          _isTesting = false;
          _progress = null;
        });
      }
    }
  }

  /// Turns a connection failure into a message fit for the screen.
  ///
  /// Typed API errors already carry one (translated by [describeError]); a
  /// raw [DioException] (whose text dumps request internals such as browser
  /// CORS notes) is reduced to what the user can act on.
  String _describeError(Object error) {
    final l10n = context.l10n;
    if (error is ApiError) return describeError(error, l10n);
    if (error is DioException) {
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => l10n.instanceErrorTimeout,
        DioExceptionType.badResponse => l10n.instanceErrorHttpStatus(
          '${error.response?.statusCode}',
        ),
        _ => l10n.instanceErrorUnreachable,
      };
    }
    if (error is StateError) {
      return SensitiveDataRedactor.redact(error.message);
    }
    return describeError(error, l10n);
  }

  /// Returns a short human-readable label describing the active qBittorrent
  /// auth mode, used in the test-connection feedback message.
  String _authModeLabel(Instance instance) {
    if (instance.apiKey.isEmpty) return context.l10n.instanceAuthCustomHeader;
    if (instance.apiKey.contains(':')) {
      return context.l10n.instanceAuthUsernamePassword;
    }
    return context.l10n.instanceAuthApiKey;
  }

  /// Flags the edited Jellyfin instance when [error] reports that its stored
  /// session was rejected, so the settings list asks for a new sign-in.
  void _markSessionExpiredIfRejected(Object error) {
    final instanceId = widget.instanceId;
    if (instanceId == null ||
        error is! UnauthorizedError ||
        !error.message.contains('session has expired')) {
      return;
    }
    ref.read(jellyfinSessionExpiredProvider.notifier).markExpired(instanceId);
  }

  /// Whether the edited Jellyfin instance was flagged as having an expired
  /// session.
  bool get _sessionExpired {
    final instanceId = widget.instanceId;
    return instanceId != null &&
        ref.read(jellyfinSessionExpiredProvider).contains(instanceId);
  }

  /// Checks whether the [InstanceHeader] list already carries an
  /// `Authorization` entry — typically added via "Add Basic Auth" in
  /// Advanced Settings.
  bool get _hasAuthorizationHeader => _headers.any(
    (h) => h.name.toLowerCase() == 'authorization' && h.value.trim().isNotEmpty,
  );

  Future<void> _save() async {
    if (_isBusy || !_formKey.currentState!.validate()) return;
    final operationGeneration = ++_operationGeneration;

    setState(() {
      _isSaving = true;
      _progress = _type == InstanceType.jellyfin
          ? _InstanceProgress.authenticating
          : _InstanceProgress.validating;
      _testMessage = null;
      _testSuccess = false;
    });

    final instance = _formInstance.copyWith(id: widget.instanceId);

    try {
      await ref
          .read(instancesProvider.notifier)
          .validateAndSaveInstance(
            instance,
            onProgress: (phase) {
              _reportProgress(operationGeneration, switch (phase) {
                InstanceSavePhase.preparingCredentials =>
                  _InstanceProgress.authenticating,
                InstanceSavePhase.validating => _InstanceProgress.validating,
                InstanceSavePhase.saving => _InstanceProgress.saving,
              });
            },
          );
      if (!mounted || operationGeneration != _operationGeneration) return;
      if (widget.instanceId == null) {
        ref.read(instanceEditDraftProvider).clear();
      }
      context.pop();
    } catch (e, stackTrace) {
      logger.warning(
        '[InstanceEditScreen] Instance validation failed',
        e,
        stackTrace,
      );
      _markSessionExpiredIfRejected(e);
      if (mounted && operationGeneration == _operationGeneration) {
        setState(() {
          _testMessage = context.l10n.instanceValidationFailed(
            _describeError(e),
          );
          _testSuccess = false;
        });
      }
    } finally {
      if (mounted && operationGeneration == _operationGeneration) {
        setState(() {
          _isSaving = false;
          _progress = null;
        });
      }
    }
  }

  String? get _alternativeUrl {
    final value = _alternativeUrlController.text.trim();
    if (value.isEmpty) {
      return null;
    }
    return value;
  }

  /// Builds an [Instance] from the current form values, without an id.
  Instance get _formInstance => Instance(
    label: _nameController.text.trim(),
    url: _urlController.text.trim(),
    alternativeUrl: _alternativeUrl,
    apiKey: _apiKeyController.text.trim(),
    type: _type,
    mode: _slowMode ? InstanceMode.slow : InstanceMode.normal,
    headers: _headers,
    userSession: _existingSession,
  );

  Future<void> _delete() async {
    final instanceId = widget.instanceId;
    if (instanceId == null || _isBusy) return;
    final operationGeneration = ++_operationGeneration;
    setState(() {
      _isDeleting = true;
      _progress = _type == InstanceType.jellyfin
          ? _InstanceProgress.connectors
          : _InstanceProgress.removing;
    });

    final l10n = context.l10n;
    try {
      final notifier = ref.read(instancesProvider.notifier);
      final existing = notifier.getInstanceById(instanceId);
      // Undo the remote setup first: it needs the stored session, which the
      // local removal discards. Failures are reported, never blocking.
      final cleanupFailures = existing?.type == InstanceType.jellyfin
          ? await ref
                .read(jellyfinConnectSetupServiceProvider)
                .disconnect(
                  existing!,
                  onProgress: (phase) {
                    _reportProgress(operationGeneration, switch (phase) {
                      JellyfinDisconnectPhase.connectors =>
                        _InstanceProgress.connectors,
                      JellyfinDisconnectPhase.revokeKey =>
                        _InstanceProgress.revokeKey,
                      JellyfinDisconnectPhase.signOut =>
                        _InstanceProgress.signOut,
                    });
                  },
                )
          : const <String>[];
      _reportProgress(operationGeneration, _InstanceProgress.removing);
      await notifier.removeInstance(instanceId);
      if (!mounted || operationGeneration != _operationGeneration) return;
      final messenger = ScaffoldMessenger.of(context);
      context.pop();
      if (cleanupFailures.isNotEmpty) {
        messenger.showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 8),
            content: Text(
              l10n.instanceRemovedCleanupFailed(cleanupFailures.join('\n')),
            ),
          ),
        );
      }
    } catch (error, stackTrace) {
      logger.error(
        '[InstanceEditScreen] Failed to delete instance',
        error,
        stackTrace,
      );
      if (mounted && operationGeneration == _operationGeneration) {
        setState(() {
          _testSuccess = false;
          _testMessage = l10n.instanceDeleteFailed(_describeError(error));
        });
      }
    } finally {
      if (mounted && operationGeneration == _operationGeneration) {
        setState(() {
          _isDeleting = false;
          _progress = null;
        });
      }
    }
  }

  void _reportProgress(int generation, _InstanceProgress phase) {
    if (mounted && generation == _operationGeneration) {
      setState(() => _progress = phase);
    }
  }

  String _progressLabel(BuildContext context, _InstanceProgress phase) {
    final l10n = context.l10n;
    return switch (phase) {
      _InstanceProgress.authenticating => l10n.instanceProgressAuthenticating,
      _InstanceProgress.validating => l10n.instanceProgressValidating,
      _InstanceProgress.saving => l10n.instanceProgressSaving,
      _InstanceProgress.connectors => l10n.instanceProgressRemovingConnectors,
      _InstanceProgress.revokeKey => l10n.instanceProgressRevokingKey,
      _InstanceProgress.signOut => l10n.instanceProgressSigningOut,
      _InstanceProgress.removing => l10n.instanceProgressRemoving,
    };
  }

  /// Helper text of the API Key field for Jellyfin, naming the signed-in
  /// user when a session is stored.
  String get _jellyfinApiKeyHelperText {
    final l10n = context.l10n;
    if (_sessionExpired) {
      return l10n.instanceJellyfinHelperSessionExpired;
    }
    final session = _existingSession;
    if (session != null) {
      final user = session.userName ?? l10n.instanceJellyfinFallbackUser;
      return l10n.instanceJellyfinHelperSignedIn(user);
    }
    return l10n.instanceJellyfinHelperDefault;
  }

  bool get _isBusy =>
      _isTesting || _isSaving || _isDeleting || _isConfiguringConnect;

  /// Runs the Radarr/Sonarr → Jellyfin connector setup for the saved
  /// Jellyfin instance, then shows one result line per *arr instance.
  ///
  /// Pairing only ever runs from this explicit action, never on save, and
  /// uses the saved instance so it signs in with the stored session rather
  /// than unsaved form values.
  Future<void> _configureJellyfinConnect() async {
    final instanceId = widget.instanceId;
    if (instanceId == null || _isBusy) return;
    final saved = ref
        .read(instancesProvider.notifier)
        .getInstanceById(instanceId);
    if (saved == null) return;
    final operationGeneration = ++_operationGeneration;

    setState(() => _isConfiguringConnect = true);
    final instances = ref.read(instancesProvider).instances;
    final arrInstances = instances
        .where(
          (instance) =>
              instance.type == InstanceType.radarr ||
              instance.type == InstanceType.sonarr,
        )
        .toList();
    final ledger = OperationProgressLedger([
      for (final instance in arrInstances) instance.label,
    ]);
    var targets = arrInstances;
    var source = saved;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      while (mounted && operationGeneration == _operationGeneration) {
        if (targets.isEmpty) {
          messenger.showSnackBar(
            SnackBar(content: Text(l10n.settingsNoRadarrSonarrInstances)),
          );
          return;
        }
        final progress = OperationProgressDialog.show(
          navigator,
          title: l10n.instanceLibraryAutoUpdateSetupTitle,
          ledger: ledger,
        );
        try {
          final outcomes = <int, bool>{};
          final results = await ref
              .read(jellyfinConnectSetupServiceProvider)
              .configureForAllArrInstances(
                jellyfinInstance: source,
                instances: targets,
                onProgress: (index, succeeded) {
                  final progressIndex = arrInstances.indexWhere(
                    (original) => original.id == targets[index].id,
                  );
                  if (succeeded == null) {
                    progress.start(progressIndex);
                  } else {
                    outcomes[index] = succeeded;
                    progress.finish(progressIndex, succeeded: succeeded);
                  }
                },
              );
          if (!mounted || operationGeneration != _operationGeneration) return;
          // The service may mint the device-owned key during initial setup.
          // Accept that service-owned metadata change only, not another target,
          // auth, URL or configuration change.
          final after = ref
              .read(instancesProvider.notifier)
              .getInstanceById(instanceId);
          final sameSource =
              after != null &&
              source
                  .copyWith(
                    ownedApiKey: after.ownedApiKey,
                    ownedApiKeyDevice: after.ownedApiKeyDevice,
                  )
                  .sameConfiguredTarget(after);
          final complete =
              results.length == targets.length &&
              outcomes.length == targets.length &&
              List.generate(
                targets.length,
                (i) => i,
              ).every((i) => outcomes[i] == results[i].isSuccess);
          final failed = <Instance>[
            if (complete)
              for (var i = 0; i < targets.length; i++)
                if (!results[i].isSuccess) targets[i],
          ];
          final retry = await progress.showResult(
            results.map((result) => result.message).join('\n'),
            retryFailed: sameSource && failed.isNotEmpty,
            manualVerification: !sameSource || !complete,
          );
          if (!retry ||
              !mounted ||
              operationGeneration != _operationGeneration) {
            return;
          }
          final current = {
            for (final instance in ref.read(instancesProvider).instances)
              instance.id: instance,
          };
          if (!sameSource ||
              !after.sameConfiguredTarget(current[after.id]) ||
              failed.any(
                (instance) =>
                    !instance.sameConfiguredTarget(current[instance.id]),
              )) {
            messenger.showSnackBar(
              SnackBar(content: Text(l10n.operationRetryBlocked)),
            );
            return;
          }
          source = current[after.id]!;
          targets = [for (final instance in failed) current[instance.id]!];
        } catch (e, stackTrace) {
          logger.error(
            '[InstanceEditScreen] Jellyfin connector setup failed',
            e,
            stackTrace,
          );
          if (mounted && operationGeneration == _operationGeneration) {
            await progress.showResult(
              l10n.instanceSetupFailed(_describeError(e)),
              manualVerification: true,
            );
          }
          return;
        } finally {
          progress.close();
        }
      }
    } catch (e, stackTrace) {
      logger.error(
        '[InstanceEditScreen] Jellyfin connector setup failed',
        e,
        stackTrace,
      );
      if (!mounted || operationGeneration != _operationGeneration) return;
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.instanceSetupFailed(_describeError(e)))),
      );
    } finally {
      if (mounted && operationGeneration == _operationGeneration) {
        setState(() => _isConfiguringConnect = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.instanceId != null;
    final tourKeys = ref.watch(appTourKeysProvider);

    final instancesState = ref.watch(instancesProvider);
    ref.watch(jellyfinSessionExpiredProvider);
    if (isEditing && !_initialized) {
      final existing = widget.instanceId == null
          ? null
          : instancesState.instances
                .where((i) => i.id == widget.instanceId)
                .firstOrNull;
      if (existing != null) {
        _populateFromInstance(existing);
      } else if (!instancesState.isLoading) {
        _notFound = true;
      }
    }

    final editing = isEditing
        ? instancesState.instances
              .where((instance) => instance.id == widget.instanceId)
              .firstOrNull
        : null;

    return PopScope(
      onPopInvokedWithResult: (didPop, result) {
        if (didPop && widget.instanceId == null) {
          ref.read(instanceEditDraftProvider).clear();
        }
      },
      child: Scaffold(
        bottomNavigationBar: _progress == null
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        liveRegion: true,
                        child: Text(_progressLabel(context, _progress!)),
                      ),
                      const SizedBox(height: 8),
                      const LinearProgressIndicator(),
                    ],
                  ),
                ),
              ),
        appBar: AppBar(
          title: Text(
            isEditing
                ? context.l10n.instanceEditTitle
                : context.l10n.settingsAddInstance,
          ),
          actions: [
            if (isEditing && _initialized)
              IconButton(
                icon: const Icon(Icons.delete),
                onPressed: _isBusy ? null : _confirmDelete,
              ),
          ],
        ),
        body: Column(
          children: [
            if (editing?.credentialsUnreadable == true)
              Material(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(
                        Icons.key_off_outlined,
                        color: Theme.of(context).colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          context.l10n.settingsCredentialsUnreadable,
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(child: _buildBody(context, isEditing, tourKeys)),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    bool isEditing,
    AppTourKeys tourKeys,
  ) {
    if (isEditing && !_initialized) {
      if (_notFound) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.error_outline, size: 48),
                const SizedBox(height: 16),
                Text(
                  context.l10n.instanceNotFoundTitle,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  context.l10n.instanceNotFoundMessage,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: () => context.canPop() ? context.pop() : null,
                  child: Text(context.l10n.instanceGoBack),
                ),
              ],
            ),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _InstanceTypeSelector(
              key: tourKeys.instanceTypeSelectorKey,
              selected: _type,
              onChanged: (type) {
                setState(() => _type = type);
                _saveDraft();
              },
            ),
            const SizedBox(height: 24),

            TextFormField(
              key: tourKeys.instanceNameFieldKey,
              controller: _nameController,
              decoration: InputDecoration(
                labelText: context.l10n.instanceNameLabel,
                hintText: context.l10n.instanceNameHint,
                border: const OutlineInputBorder(),
              ),
              validator: (value) => value == null || value.isEmpty
                  ? context.l10n.instanceRequired
                  : null,
            ),
            const SizedBox(height: 16),

            TextFormField(
              key: tourKeys.instanceUrlFieldKey,
              controller: _urlController,
              decoration: InputDecoration(
                labelText: context.l10n.instanceUrlLabel,
                hintText: 'http://192.168.1.10:7878',
                border: const OutlineInputBorder(),
                helperText: context.l10n.instanceUrlHelper,
              ),
              keyboardType: TextInputType.url,
              validator: (value) {
                final url = value?.trim() ?? '';
                if (url.isEmpty) {
                  return context.l10n.instanceRequired;
                }
                final uri = Uri.tryParse(url);
                if (uri == null ||
                    uri.host.isEmpty ||
                    (!uri.isScheme('http') && !uri.isScheme('https'))) {
                  return context.l10n.instanceUrlInvalid;
                }
                return null;
              },
            ),
            const SizedBox(height: 16),

            TextFormField(
              controller: _alternativeUrlController,
              decoration: InputDecoration(
                labelText: context.l10n.instanceAlternativeUrl,
                hintText: 'https://media.example.com',
                border: const OutlineInputBorder(),
                helperText: context.l10n.instanceAlternativeUrlHelper,
              ),
              keyboardType: TextInputType.url,
              validator: (value) {
                final alternativeUrl = value?.trim() ?? '';
                if (alternativeUrl.isEmpty) {
                  return null;
                }
                final uri = Uri.tryParse(alternativeUrl);
                if (uri == null ||
                    uri.host.isEmpty ||
                    (!uri.isScheme('http') && !uri.isScheme('https'))) {
                  return context.l10n.instanceUrlInvalid;
                }
                if (alternativeUrl == _urlController.text.trim()) {
                  return context.l10n.instanceAlternativeUrlSameAsPrimary;
                }
                return null;
              },
            ),
            const SizedBox(height: 16),

            if (_type == InstanceType.jellyfin && _sessionExpired) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        context.l10n.instanceJellyfinSessionExpiredBanner,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],

            TextFormField(
              key: tourKeys.instanceApiKeyFieldKey,
              controller: _apiKeyController,
              obscureText: _obscureApiKey,
              decoration: InputDecoration(
                labelText: context.l10n.instanceApiKeyLabel,
                border: const OutlineInputBorder(),
                helperText: _type == InstanceType.qbittorrent
                    ? context.l10n.instanceQbittorrentApiKeyHelper
                    : _type == InstanceType.jellyfin
                    ? _jellyfinApiKeyHelperText
                    : null,
                helperMaxLines: 4,
                suffixIcon: IconButton(
                  tooltip: _obscureApiKey
                      ? context.l10n.instanceShowApiKey
                      : context.l10n.instanceHideApiKey,
                  icon: Icon(
                    _obscureApiKey
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _obscureApiKey = !_obscureApiKey),
                ),
              ),
              validator: (value) {
                final isEmpty = value == null || value.isEmpty;
                if (_type == InstanceType.qbittorrent ||
                    _type == InstanceType.jellyfin) {
                  final hasSession =
                      _type == InstanceType.jellyfin &&
                      _existingSession != null &&
                      !_sessionExpired;
                  if (isEmpty && !_hasAuthorizationHeader && !hasSession) {
                    return _sessionExpired
                        ? context.l10n.instanceApiKeySessionExpiredValidation
                        : context.l10n.instanceApiKeyOrBasicAuthRequired;
                  }
                  return null;
                }
                return isEmpty ? context.l10n.instanceRequired : null;
              },
            ),
            const SizedBox(height: 16),

            ExpansionTile(
              title: Text(context.l10n.instanceAdvancedSettings),
              subtitle: Text(context.l10n.instanceAdvancedSettingsSubtitle),
              children: [
                SwitchListTile(
                  title: Text(context.l10n.instanceSlowMode),
                  subtitle: Text(context.l10n.instanceSlowModeSubtitle),
                  value: _slowMode,
                  onChanged: (value) => setState(() => _slowMode = value),
                ),
                const Divider(),
                ListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _headers.length,
                  itemBuilder: (context, index) {
                    final header = _headers[index];
                    return ListTile(
                      title: Text(header.name),
                      subtitle: Text(maskedInstanceHeaderValue(header)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete),
                        onPressed: () {
                          setState(() {
                            _headers.removeAt(index);
                          });
                          _saveDraft();
                        },
                      ),
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Wrap(
                    alignment: WrapAlignment.spaceEvenly,
                    children: [
                      TextButton.icon(
                        onPressed: _addHeaderDialog,
                        icon: const Icon(Icons.add),
                        label: Text(context.l10n.instanceAddHeader),
                      ),
                      TextButton.icon(
                        onPressed: _addBasicAuthDialog,
                        icon: const Icon(Icons.lock),
                        label: Text(context.l10n.instanceAddBasicAuth),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            OutlinedButton.icon(
              key: tourKeys.instanceTestConnectionKey,
              onPressed: _isBusy ? null : _testConnection,
              icon: const Icon(Icons.wifi),
              label: Text(context.l10n.instanceTestConnection),
            ),
            if (_testMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _testMessage!,
                style: TextStyle(
                  color: _testSuccess ? Colors.green : Colors.red,
                ),
                textAlign: TextAlign.center,
              ),
            ],

            if (_type == InstanceType.jellyfin && isEditing) ...[
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _isBusy ? null : _configureJellyfinConnect,
                icon: _isConfiguringConnect
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync),
                label: Text(context.l10n.instanceSetUpLibraryAutoUpdate),
              ),
            ],

            const SizedBox(height: 32),

            FilledButton(
              key: tourKeys.instanceSaveKey,
              onPressed: _isBusy ? null : _save,
              child: Text(context.l10n.instanceSave),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addHeaderDialog() async {
    final nameCtrl = TextEditingController();
    final valueCtrl = TextEditingController();
    final draft = _formDraft();

    await showDialog(
      context: context,
      useRootNavigator: true,
      builder: (context) => AppAlertDialog(
        title: Text(context.l10n.instanceAddHeader),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              decoration: InputDecoration(
                labelText: context.l10n.instanceHeaderName,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: valueCtrl,
              decoration: InputDecoration(
                labelText: context.l10n.instanceHeaderValue,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () {
              if (nameCtrl.text.isNotEmpty && valueCtrl.text.isNotEmpty) {
                setState(() {
                  _headers.add(
                    InstanceHeader(name: nameCtrl.text, value: valueCtrl.text),
                  );
                });
                _saveDraft();
              }
              Navigator.pop(context);
            },
            child: Text(context.l10n.commonAdd),
          ),
        ],
      ),
    );
    _restoreFormDraft(draft);
  }

  Future<void> _addBasicAuthDialog() async {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final draft = _formDraft();

    await showDialog(
      context: context,
      useRootNavigator: true,
      builder: (context) => AppAlertDialog(
        title: Text(context.l10n.instanceBasicAuthTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(context.l10n.instanceBasicAuthBase64Note),
            const SizedBox(height: 8),
            TextField(
              controller: userCtrl,
              autofillHints: const [AutofillHints.username],
              decoration: InputDecoration(
                labelText: context.l10n.instanceUsername,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: passCtrl,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(
                labelText: context.l10n.instancePassword,
              ),
              obscureText: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () {
              if (userCtrl.text.isNotEmpty && passCtrl.text.isNotEmpty) {
                final raw = '${userCtrl.text}:${passCtrl.text}';
                final encoded = base64Encode(utf8.encode(raw));
                setState(() {
                  _headers.add(
                    InstanceHeader(
                      name: 'Authorization',
                      value: 'Basic $encoded',
                    ),
                  );
                });
                _saveDraft();
              }
              Navigator.pop(context);
            },
            child: Text(context.l10n.commonAdd),
          ),
        ],
      ),
    );
    _restoreFormDraft(draft);
  }

  ({String name, String url, String alternativeUrl, String apiKey})
  _formDraft() {
    return (
      name: _nameController.text,
      url: _urlController.text,
      alternativeUrl: _alternativeUrlController.text,
      apiKey: _apiKeyController.text,
    );
  }

  void _saveDraft() {
    if (widget.instanceId != null) return;
    ref
        .read(instanceEditDraftProvider)
        .save(
          name: _nameController.text,
          url: _urlController.text,
          alternativeUrl: _alternativeUrlController.text,
          apiKey: _apiKeyController.text,
          type: _type,
          headers: _headers,
        );
  }

  void _restoreFormDraft(
    ({String name, String url, String alternativeUrl, String apiKey}) draft,
  ) {
    if (_nameController.text != draft.name) {
      _nameController.text = draft.name;
    }
    if (_urlController.text != draft.url) {
      _urlController.text = draft.url;
    }
    if (_alternativeUrlController.text != draft.alternativeUrl) {
      _alternativeUrlController.text = draft.alternativeUrl;
    }
    if (_apiKeyController.text != draft.apiKey) {
      _apiKeyController.text = draft.apiKey;
    }
  }

  void _confirmDelete() {
    showDialog(
      context: context,
      builder: (context) => AppAlertDialog(
        title: Text(context.l10n.instanceDeleteTitle),
        content: Text(
          _type == InstanceType.jellyfin
              ? context.l10n.instanceDeleteJellyfinWarning
              : context.l10n.instanceDeleteWarning,
        ),
        actions: [
          TextButton(
            onPressed: () => context.pop(),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () async {
              context.pop();
              await _delete();
            },
            child: Text(
              context.l10n.commonDelete,
              style: const TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );
  }
}

/// In-memory draft of a new instance form.
///
/// Kept on the provider container so a rebuilt add-instance route restores
/// Name, URL, and headers instead of opening an empty form.
class InstanceEditDraft {
  /// Display name of the instance being drafted.
  String name = '';

  /// Primary URL entered in the form.
  String url = '';

  /// Alternative URL entered in the form, empty when none was given.
  String alternativeUrl = '';

  /// API key entered in the form, empty until the user pastes one.
  String apiKey = '';

  /// Instance type chosen so far, `null` until the user picks one.
  InstanceType? type;

  /// Custom headers entered so far, including Basic Auth credentials.
  List<InstanceHeader> headers = [];

  /// Replaces the draft with the current form values.
  void save({
    required String name,
    required String url,
    required String alternativeUrl,
    required String apiKey,
    required InstanceType type,
    required List<InstanceHeader> headers,
  }) {
    this.name = name;
    this.url = url;
    this.alternativeUrl = alternativeUrl;
    this.apiKey = apiKey;
    this.type = type;
    this.headers = List<InstanceHeader>.from(headers);
  }

  /// Drops the draft after the instance is saved.
  void clear() {
    name = '';
    url = '';
    alternativeUrl = '';
    apiKey = '';
    type = null;
    headers = [];
  }
}

/// Draft used while adding an instance.
final instanceEditDraftProvider = Provider<InstanceEditDraft>(
  (ref) => InstanceEditDraft(),
);

/// Returns [header.value], or a mask when the header can carry a credential.
///
/// Sensitive names are matched case-insensitively: `authorization`,
/// `proxy-authorization`, `cookie`, and any name containing `token`,
/// `secret`, `key`, or `password`. A `Basic` or `Bearer` value keeps that
/// scheme and hides the credential.
String maskedInstanceHeaderValue(InstanceHeader header) {
  if (!_isSensitiveInstanceHeader(header.name)) return header.value;
  final value = header.value.trimLeft();
  final lower = value.toLowerCase();
  if (lower.startsWith('basic ')) return 'Basic ••••••••';
  if (lower.startsWith('bearer ')) return 'Bearer ••••••••';
  return '••••••••';
}

bool _isSensitiveInstanceHeader(String name) {
  final lower = name.toLowerCase();
  if (lower == 'authorization' ||
      lower == 'proxy-authorization' ||
      lower == 'cookie') {
    return true;
  }
  return lower.contains('token') ||
      lower.contains('secret') ||
      lower.contains('key') ||
      lower.contains('password');
}

/// Picks the service type of the instance.
///
/// The options share one row, or take a row each when the system text size is
/// enlarged, so the names never shrink to fit.
class _InstanceTypeSelector extends StatelessWidget {
  const _InstanceTypeSelector({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  static const _maxRowTextScale = 1.1;

  final InstanceType selected;
  final ValueChanged<InstanceType> onChanged;

  @override
  Widget build(BuildContext context) {
    final isEnlarged =
        MediaQuery.textScalerOf(context).scale(1) > _maxRowTextScale;
    if (!isEnlarged) {
      return _selector(
        Axis.horizontal,
        const EdgeInsets.symmetric(horizontal: paddingXs, vertical: paddingSm),
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: _selector(
        Axis.vertical,
        const EdgeInsets.symmetric(horizontal: paddingLg, vertical: paddingMd),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLg),
        ),
      ),
    );
  }

  Widget _selector(
    Axis direction,
    EdgeInsets segmentPadding, {
    OutlinedBorder? shape,
  }) => SegmentedButton<InstanceType>(
    direction: direction,
    showSelectedIcon: false,
    segments: [
      _segment(InstanceType.radarr, Icons.movie, 'Radarr', direction),
      _segment(InstanceType.sonarr, Icons.tv, 'Sonarr', direction),
      _segment(
        InstanceType.qbittorrent,
        Icons.download,
        'qBittorrent',
        direction,
      ),
      _segment(InstanceType.jellyfin, Icons.dns, 'Jellyfin', direction),
    ],
    style: SegmentedButton.styleFrom(
      alignment: direction == Axis.vertical
          ? AlignmentDirectional.centerStart
          : null,
      padding: segmentPadding,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      shape: shape,
    ),
    selected: {selected},
    onSelectionChanged: (selection) => onChanged(selection.first),
  );

  ButtonSegment<InstanceType> _segment(
    InstanceType type,
    IconData icon,
    String name,
    Axis selectorDirection,
  ) => ButtonSegment(
    value: type,
    label: _TypeSegmentLabel(
      icon: icon,
      name: name,
      direction: flipAxis(selectorDirection),
    ),
  );
}

class _TypeSegmentLabel extends StatelessWidget {
  const _TypeSegmentLabel({
    required this.icon,
    required this.name,
    required this.direction,
  });

  final IconData icon;
  final String name;
  final Axis direction;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Flex(
        direction: direction,
        mainAxisSize: MainAxisSize.min,
        spacing: direction == Axis.vertical ? paddingXs : paddingSm,
        children: [
          Icon(icon),
          Text(name, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}
