import 'package:equatable/equatable.dart';
import 'package:uuid/uuid.dart';

import '../shared/shared.dart';
import '../shared/root_folder.dart';

/// Defines the type of Arrmate instance.
enum InstanceType {
  radarr('Radarr'),
  sonarr('Sonarr'),
  qbittorrent('qBittorrent'),
  jellyfin('Jellyfin');

  final String label;
  const InstanceType(this.label);
}

/// Defines the operating mode of the instance.
///
/// [normal] - Standard operations.
/// [slow] - Extended timeouts for slower connections.
enum InstanceMode {
  normal,
  slow;

  bool get isSlow => this == InstanceMode.slow;
}

/// Represents a custom HTTP header for an instance.
class InstanceHeader extends Equatable {
  final String id;

  /// Header name (e.g., 'Authorization').
  final String name;

  /// Header value.
  final String value;

  InstanceHeader({String? id, required String name, required String value})
    : id = id ?? const Uuid().v4(),
      name = name.replaceAll(':', '').trim(),
      value = value.trim();

  factory InstanceHeader.fromJson(Map<String, dynamic> json) {
    return InstanceHeader(
      id: json['id'] as String?,
      name: json['name'] as String,
      value: json['value'] as String,
    );
  }

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'value': value};
  }

  @override
  List<Object?> get props => [id, name, value];
}

/// A signed-in user session persisted in place of a password.
///
/// Jellyfin exchanges `username:password` — carried by a Basic
/// `Authorization` header, not the API Key field — for an access token that
/// stays valid until it is logged out or its device is revoked; there is no
/// refresh token. Arrmate stores only this token, never the password, so an
/// expired session asks the user to sign in again instead of replaying a
/// stored secret.
class InstanceUserSession extends Equatable {
  /// Access token returned by the sign-in request.
  final String accessToken;

  /// Id of the signed-in user, used to scope per-user requests.
  final String? userId;

  /// Name of the signed-in user, shown in the instance settings.
  final String? userName;

  /// Device id the token was issued to. Reused on every sign-in for this
  /// instance so the server replaces the previous session instead of
  /// registering a new device each time.
  final String deviceId;

  /// Whether the signed-in user is a server administrator.
  final bool isAdministrator;

  /// Tag of the app installation that signed in. A backup restored on
  /// another device carries the session but not this device's tag, so that
  /// device never signs the session out on the server.
  final String? deviceTag;

  const InstanceUserSession({
    required this.accessToken,
    required this.deviceId,
    this.userId,
    this.userName,
    this.isAdministrator = false,
    this.deviceTag,
  });

  factory InstanceUserSession.fromJson(Map<String, dynamic> json) {
    return InstanceUserSession(
      accessToken: json['accessToken'] as String,
      deviceId: json['deviceId'] as String,
      userId: json['userId'] as String?,
      userName: json['userName'] as String?,
      isAdministrator: json['isAdministrator'] as bool? ?? false,
      deviceTag: json['deviceTag'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'accessToken': accessToken,
      'deviceId': deviceId,
      'userId': ?userId,
      'userName': ?userName,
      'isAdministrator': isAdministrator,
      'deviceTag': ?deviceTag,
    };
  }

  @override
  List<Object?> get props => [
    accessToken,
    userId,
    userName,
    deviceId,
    isAdministrator,
    deviceTag,
  ];

  /// Never includes [accessToken], so logging a session cannot leak it.
  @override
  String toString() =>
      'InstanceUserSession(userName: $userName, deviceId: $deviceId)';
}

/// Represents the running status of an instance.
class InstanceStatus extends Equatable {
  final String appName;
  final String instanceName;
  final String version;

  /// Whether the instance is running in debug mode.
  final bool? isDebug;
  final String? authentication;
  final DateTime? startTime;
  final String? urlBase;

  const InstanceStatus({
    required this.appName,
    required this.instanceName,
    required this.version,
    this.isDebug,
    this.authentication,
    this.startTime,
    this.urlBase,
  });

  factory InstanceStatus.fromJson(Map<String, dynamic> json) {
    return InstanceStatus(
      appName: json['appName'] as String,
      instanceName: json['instanceName'] as String,
      version: json['version'] as String,
      isDebug: json['isDebug'] as bool?,
      authentication: json['authentication'] as String?,
      startTime: json['startTime'] != null
          ? DateTime.tryParse(json['startTime'] as String)
          : null,
      urlBase: json['urlBase'] as String?,
    );
  }

  @override
  List<Object?> get props => [
    appName,
    instanceName,
    version,
    isDebug,
    authentication,
    startTime,
    urlBase,
  ];
}

/// Represents a connection to a Radarr or Sonarr instance.
class Instance extends Equatable {
  final String id;
  final InstanceType type;

  /// Connection mode (Normal/Slow).
  final InstanceMode mode;

  /// User-friendly label for the instance.
  final String label;

  /// Base URL of the instance.
  final String url;

  /// Optional URL used when the primary [url] is unavailable.
  final String? alternativeUrl;

  /// Reachable URL selected for the current network.
  final String? activeUrl;

  /// API Key for authentication.
  final String apiKey;

  /// Custom headers to include in requests.
  final List<InstanceHeader> headers;

  /// Signed-in user session that replaces a stored password (Jellyfin).
  final InstanceUserSession? userSession;

  /// Server API key Arrmate created on this Jellyfin server for the
  /// Radarr/Sonarr library auto-update connectors. Only this key is revoked
  /// when the instance is removed; a reused key belongs to someone else.
  final String? ownedApiKey;

  /// Tag of the app installation that created [ownedApiKey]. A backup
  /// restored on another device carries the key but not this device's tag,
  /// so that device never revokes it.
  final String? ownedApiKeyDevice;
  final List<RootFolder> rootFolders;
  final List<QualityProfile> qualityProfiles;
  final List<Tag> tags;
  final String? name;
  final String? version;

  /// Whether stored secrets could not be decrypted on this device.
  ///
  /// Set when a backup is restored without the OS vault key. The instance
  /// stays in the list and [apiKey] is blank until the user enters it again.
  /// The flag is not persisted: the ciphertext stays in storage until a new
  /// secret replaces it.
  final bool credentialsUnreadable;

  Instance({
    String? id,
    this.type = InstanceType.radarr,
    this.mode = InstanceMode.normal,
    this.label = '',
    this.url = '',
    this.alternativeUrl,
    this.activeUrl,
    this.apiKey = '',
    this.headers = const [],
    this.userSession,
    this.ownedApiKey,
    this.ownedApiKeyDevice,
    this.rootFolders = const [],
    this.qualityProfiles = const [],
    this.tags = const [],
    this.name,
    this.version,
    this.credentialsUnreadable = false,
  }) : id = id ?? const Uuid().v4();

  factory Instance.fromJson(Map<String, dynamic> json) {
    return Instance(
      id: json['id'] as String,
      type: InstanceType.values.firstWhere(
        (e) => e.name == json['type'],
        orElse: () => InstanceType.radarr,
      ),
      mode: InstanceMode.values.firstWhere(
        (e) => e.name == json['mode'],
        orElse: () => InstanceMode.normal,
      ),
      label: json['label'] as String,
      url: json['url'] as String,
      alternativeUrl: json['alternativeUrl'] as String?,
      apiKey: json['apiKey'] as String,
      headers:
          (json['headers'] as List<dynamic>?)
              ?.map((e) => InstanceHeader.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      userSession: json['userSession'] is Map<String, dynamic>
          ? InstanceUserSession.fromJson(
              json['userSession'] as Map<String, dynamic>,
            )
          : null,
      ownedApiKey: json['ownedApiKey'] as String?,
      ownedApiKeyDevice: json['ownedApiKeyDevice'] as String?,
      rootFolders:
          (json['rootFolders'] as List<dynamic>?)
              ?.map((e) => RootFolder.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      qualityProfiles:
          (json['qualityProfiles'] as List<dynamic>?)
              ?.map((e) => QualityProfile.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      tags:
          (json['tags'] as List<dynamic>?)
              ?.map((e) => Tag.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [],
      name: json['name'] as String?,
      version: json['version'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type.name,
      'mode': mode.name,
      'label': label,
      'url': url,
      if (alternativeUrl != null) 'alternativeUrl': alternativeUrl,
      'apiKey': apiKey,
      'headers': headers.map((e) => e.toJson()).toList(),
      'userSession': ?userSession?.toJson(),
      'ownedApiKey': ?ownedApiKey,
      'ownedApiKeyDevice': ?ownedApiKeyDevice,
      'rootFolders': rootFolders.map((e) => e.toJson()).toList(),
      'qualityProfiles': qualityProfiles.map((e) => e.toJson()).toList(),
      'tags': tags.map((e) => e.toJson()).toList(),
      if (name != null) 'name': name,
      if (version != null) 'version': version,
    };
  }

  /// Generates the map of headers for HTTP requests.
  ///
  /// Includes 'X-Api-Key' and any custom [headers].
  Map<String, String> get authHeaders {
    final map = <String, String>{'X-Api-Key': apiKey};
    for (final header in headers) {
      map[header.name] = header.value;
    }
    return map;
  }

  /// URL selected for API and media requests.
  String get effectiveUrl => activeUrl ?? url;

  /// Ordered unique URLs that can serve requests for this instance.
  List<String> get connectionUrls {
    final urls = <String>[];
    for (final candidate in [effectiveUrl, url, alternativeUrl]) {
      final normalized = candidate?.trim().replaceFirst(RegExp(r'/+$'), '');
      if (normalized != null &&
          normalized.isNotEmpty &&
          !urls.contains(normalized)) {
        urls.add(normalized);
      }
    }
    return urls.isEmpty ? [url.trim()] : urls;
  }

  Uri get baseUri => Uri.parse(effectiveUrl);

  /// Compares the complete configured target, ignoring only a runtime switch
  /// between its previously configured primary and alternative URLs.
  bool sameConfiguredTarget(Instance? current) {
    if (current == null) return false;
    String normalize(String url) => url.trim().replaceFirst(RegExp(r'/+$'), '');
    final allowed = {
      normalize(url),
      if (alternativeUrl != null) normalize(alternativeUrl!),
    };
    return allowed.contains(normalize(effectiveUrl)) &&
        allowed.contains(normalize(current.effectiveUrl)) &&
        copyWith(activeUrl: url) == current.copyWith(activeUrl: url);
  }

  /// Determines the appropriate timeout duration for a given operation.
  ///
  /// Varies based on [InstanceMode] and operation type.
  Duration timeout(InstanceTimeout timeout) {
    switch (timeout) {
      case InstanceTimeout.normal:
        return const Duration(seconds: 10);
      case InstanceTimeout.slow:
        return Duration(seconds: mode.isSlow ? 300 : 10);
      case InstanceTimeout.releaseSearch:
        return Duration(seconds: mode.isSlow ? 180 : 90);
      case InstanceTimeout.releaseDownload:
        return const Duration(seconds: 15);
    }
  }

  /// Returns a copy with the given fields replaced.
  ///
  /// Set [clearUserSession] to drop the stored [userSession] (e.g. when the
  /// credentials switch to an API key); it wins over [userSession].
  Instance copyWith({
    String? id,
    InstanceType? type,
    InstanceMode? mode,
    String? label,
    String? url,
    String? alternativeUrl,
    String? activeUrl,
    String? apiKey,
    List<InstanceHeader>? headers,
    InstanceUserSession? userSession,
    bool clearUserSession = false,
    String? ownedApiKey,
    String? ownedApiKeyDevice,
    List<RootFolder>? rootFolders,
    List<QualityProfile>? qualityProfiles,
    List<Tag>? tags,
    String? name,
    String? version,
    bool? credentialsUnreadable,
  }) {
    return Instance(
      id: id ?? this.id,
      type: type ?? this.type,
      mode: mode ?? this.mode,
      label: label ?? this.label,
      url: url ?? this.url,
      alternativeUrl: alternativeUrl ?? this.alternativeUrl,
      activeUrl: activeUrl ?? this.activeUrl,
      apiKey: apiKey ?? this.apiKey,
      headers: headers ?? this.headers,
      userSession: clearUserSession ? null : userSession ?? this.userSession,
      ownedApiKey: ownedApiKey ?? this.ownedApiKey,
      ownedApiKeyDevice: ownedApiKeyDevice ?? this.ownedApiKeyDevice,
      rootFolders: rootFolders ?? this.rootFolders,
      qualityProfiles: qualityProfiles ?? this.qualityProfiles,
      tags: tags ?? this.tags,
      name: name ?? this.name,
      version: version ?? this.version,
      credentialsUnreadable:
          credentialsUnreadable ?? this.credentialsUnreadable,
    );
  }

  @override
  List<Object?> get props => [
    id,
    type,
    mode,
    label,
    url,
    alternativeUrl,
    activeUrl,
    apiKey,
    headers,
    userSession,
    ownedApiKey,
    ownedApiKeyDevice,
    rootFolders,
    qualityProfiles,
    tags,
    name,
    version,
    credentialsUnreadable,
  ];

  static Instance get radarrVoid => Instance(
    id: '00000000-1000-0000-0000-000000000000',
    type: InstanceType.radarr,
  );

  static Instance get sonarrVoid => Instance(
    id: '00000000-2000-0000-0000-000000000000',
    type: InstanceType.sonarr,
  );
}

/// Defines the type of timeout required for an operation.
enum InstanceTimeout { normal, slow, releaseSearch, releaseDownload }
