import 'package:equatable/equatable.dart';

/// One release as the server announces it (`GET /app/version`).
class ReleaseNotes extends Equatable {
  final int buildNumber;
  final String versionName;

  /// Written by the admin in the panel; one change per line. May be empty.
  final String changelog;

  /// Where to get this release; empty = the app's Cafe Bazaar page.
  final String storeUrl;

  const ReleaseNotes({
    required this.buildNumber,
    required this.versionName,
    this.changelog = '',
    this.storeUrl = '',
  });

  /// The changelog as separate lines, blank ones dropped.
  List<String> get changes =>
      changelog
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();

  factory ReleaseNotes.fromJson(Map<String, dynamic> json) => ReleaseNotes(
    buildNumber: (json['build_number'] as num?)?.toInt() ?? 0,
    versionName: json['version_name'] as String? ?? '',
    changelog: json['changelog'] as String? ?? '',
    storeUrl: json['store_url'] as String? ?? '',
  );

  Map<String, dynamic> toJson() => {
    'build_number': buildNumber,
    'version_name': versionName,
    'changelog': changelog,
    'store_url': storeUrl,
  };

  @override
  List<Object?> get props => [buildNumber, versionName, changelog, storeUrl];
}

/// The server's answer for this install's build number.
class VersionCheck extends Equatable {
  /// A newer release exists.
  final bool updateAvailable;

  /// Some newer release is mandatory: this build may not be played.
  final bool mandatory;

  /// The newest release, set only while [updateAvailable].
  final ReleaseNotes? latest;

  /// This build's own release, when the admin wrote notes for it: what to
  /// show once after the player has updated.
  final ReleaseNotes? current;

  const VersionCheck({
    this.updateAvailable = false,
    this.mandatory = false,
    this.latest,
    this.current,
  });

  static const upToDate = VersionCheck();

  factory VersionCheck.fromJson(Map<String, dynamic> json) {
    ReleaseNotes? notes(Object? v) =>
        v is Map<String, dynamic> ? ReleaseNotes.fromJson(v) : null;
    final latest = notes(json['latest']);
    return VersionCheck(
      updateAvailable:
          (json['update_available'] as bool? ?? false) && latest != null,
      mandatory: json['mandatory'] as bool? ?? false,
      latest: latest,
      current: notes(json['current']),
    );
  }

  Map<String, dynamic> toJson() => {
    'update_available': updateAvailable,
    'mandatory': mandatory,
    'latest': latest?.toJson(),
    'current': current?.toJson(),
  };

  @override
  List<Object?> get props => [updateAvailable, mandatory, latest, current];
}
