// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $ProjectsTable extends Projects with TableInfo<$ProjectsTable, ProjectRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProjectsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    additionalChecks: GeneratedColumn.checkTextLength(minTextLength: 1, maxTextLength: 500),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _languageMeta = const VerificationMeta('language');
  @override
  late final GeneratedColumn<String> language = GeneratedColumn<String>(
    'language',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('auto'),
  );
  static const VerificationMeta _outputPresetMeta = const VerificationMeta('outputPreset');
  @override
  late final GeneratedColumn<String> outputPreset = GeneratedColumn<String>(
    'output_preset',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('reels'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, title, language, outputPreset, createdAt, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'projects';
  @override
  VerificationContext validateIntegrity(Insertable<ProjectRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('language')) {
      context.handle(_languageMeta, language.isAcceptableOrUnknown(data['language']!, _languageMeta));
    }
    if (data.containsKey('output_preset')) {
      context.handle(_outputPresetMeta, outputPreset.isAcceptableOrUnknown(data['output_preset']!, _outputPresetMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ProjectRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProjectRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      language: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}language'])!,
      outputPreset: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}output_preset'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $ProjectsTable createAlias(String alias) {
    return $ProjectsTable(attachedDatabase, alias);
  }
}

class ProjectRow extends DataClass implements Insertable<ProjectRow> {
  final String id;
  final String title;
  final String language;
  final String outputPreset;
  final DateTime createdAt;
  final DateTime updatedAt;
  const ProjectRow({
    required this.id,
    required this.title,
    required this.language,
    required this.outputPreset,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['language'] = Variable<String>(language);
    map['output_preset'] = Variable<String>(outputPreset);
    map['created_at'] = Variable<DateTime>(createdAt);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  ProjectsCompanion toCompanion(bool nullToAbsent) {
    return ProjectsCompanion(
      id: Value(id),
      title: Value(title),
      language: Value(language),
      outputPreset: Value(outputPreset),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ProjectRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProjectRow(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      language: serializer.fromJson<String>(json['language']),
      outputPreset: serializer.fromJson<String>(json['outputPreset']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'language': serializer.toJson<String>(language),
      'outputPreset': serializer.toJson<String>(outputPreset),
      'createdAt': serializer.toJson<DateTime>(createdAt),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  ProjectRow copyWith({
    String? id,
    String? title,
    String? language,
    String? outputPreset,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => ProjectRow(
    id: id ?? this.id,
    title: title ?? this.title,
    language: language ?? this.language,
    outputPreset: outputPreset ?? this.outputPreset,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ProjectRow copyWithCompanion(ProjectsCompanion data) {
    return ProjectRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      language: data.language.present ? data.language.value : this.language,
      outputPreset: data.outputPreset.present ? data.outputPreset.value : this.outputPreset,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProjectRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('language: $language, ')
          ..write('outputPreset: $outputPreset, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, title, language, outputPreset, createdAt, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProjectRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.language == this.language &&
          other.outputPreset == this.outputPreset &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ProjectsCompanion extends UpdateCompanion<ProjectRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String> language;
  final Value<String> outputPreset;
  final Value<DateTime> createdAt;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const ProjectsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.language = const Value.absent(),
    this.outputPreset = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ProjectsCompanion.insert({
    required String id,
    required String title,
    this.language = const Value.absent(),
    this.outputPreset = const Value.absent(),
    required DateTime createdAt,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<ProjectRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? language,
    Expression<String>? outputPreset,
    Expression<DateTime>? createdAt,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (language != null) 'language': language,
      if (outputPreset != null) 'output_preset': outputPreset,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ProjectsCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String>? language,
    Value<String>? outputPreset,
    Value<DateTime>? createdAt,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return ProjectsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      language: language ?? this.language,
      outputPreset: outputPreset ?? this.outputPreset,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (language.present) {
      map['language'] = Variable<String>(language.value);
    }
    if (outputPreset.present) {
      map['output_preset'] = Variable<String>(outputPreset.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProjectsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('language: $language, ')
          ..write('outputPreset: $outputPreset, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ClipsTable extends Clips with TableInfo<$ClipsTable, ClipRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ClipsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES projects (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta('position');
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _uriMeta = const VerificationMeta('uri');
  @override
  late final GeneratedColumn<String> uri = GeneratedColumn<String>(
    'uri',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _displayNameMeta = const VerificationMeta('displayName');
  @override
  late final GeneratedColumn<String> displayName = GeneratedColumn<String>(
    'display_name',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta('durationMs');
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _widthMeta = const VerificationMeta('width');
  @override
  late final GeneratedColumn<int> width = GeneratedColumn<int>(
    'width',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _heightMeta = const VerificationMeta('height');
  @override
  late final GeneratedColumn<int> height = GeneratedColumn<int>(
    'height',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _rotationMeta = const VerificationMeta('rotation');
  @override
  late final GeneratedColumn<int> rotation = GeneratedColumn<int>(
    'rotation',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _fpsMeta = const VerificationMeta('fps');
  @override
  late final GeneratedColumn<double> fps = GeneratedColumn<double>(
    'fps',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(30),
  );
  static const VerificationMeta _hasAudioMeta = const VerificationMeta('hasAudio');
  @override
  late final GeneratedColumn<bool> hasAudio = GeneratedColumn<bool>(
    'has_audio',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("has_audio" IN (0, 1))'),
    defaultValue: const Constant(true),
  );
  static const VerificationMeta _isHdrMeta = const VerificationMeta('isHdr');
  @override
  late final GeneratedColumn<bool> isHdr = GeneratedColumn<bool>(
    'is_hdr',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_hdr" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _recordedAtMsMeta = const VerificationMeta('recordedAtMs');
  @override
  late final GeneratedColumn<int> recordedAtMs = GeneratedColumn<int>(
    'recorded_at_ms',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sizeBytesMeta = const VerificationMeta('sizeBytes');
  @override
  late final GeneratedColumn<int> sizeBytes = GeneratedColumn<int>(
    'size_bytes',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _thumbnailPathMeta = const VerificationMeta('thumbnailPath');
  @override
  late final GeneratedColumn<String> thumbnailPath = GeneratedColumn<String>(
    'thumbnail_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _accessPersistedMeta = const VerificationMeta('accessPersisted');
  @override
  late final GeneratedColumn<bool> accessPersisted = GeneratedColumn<bool>(
    'access_persisted',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("access_persisted" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _isImageMeta = const VerificationMeta('isImage');
  @override
  late final GeneratedColumn<bool> isImage = GeneratedColumn<bool>(
    'is_image',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('CHECK ("is_image" IN (0, 1))'),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    position,
    uri,
    displayName,
    durationMs,
    width,
    height,
    rotation,
    fps,
    hasAudio,
    isHdr,
    recordedAtMs,
    sizeBytes,
    thumbnailPath,
    accessPersisted,
    isImage,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'clips';
  @override
  VerificationContext validateIntegrity(Insertable<ClipRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('position')) {
      context.handle(_positionMeta, position.isAcceptableOrUnknown(data['position']!, _positionMeta));
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('uri')) {
      context.handle(_uriMeta, uri.isAcceptableOrUnknown(data['uri']!, _uriMeta));
    } else if (isInserting) {
      context.missing(_uriMeta);
    }
    if (data.containsKey('display_name')) {
      context.handle(_displayNameMeta, displayName.isAcceptableOrUnknown(data['display_name']!, _displayNameMeta));
    }
    if (data.containsKey('duration_ms')) {
      context.handle(_durationMsMeta, durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta));
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('width')) {
      context.handle(_widthMeta, width.isAcceptableOrUnknown(data['width']!, _widthMeta));
    } else if (isInserting) {
      context.missing(_widthMeta);
    }
    if (data.containsKey('height')) {
      context.handle(_heightMeta, height.isAcceptableOrUnknown(data['height']!, _heightMeta));
    } else if (isInserting) {
      context.missing(_heightMeta);
    }
    if (data.containsKey('rotation')) {
      context.handle(_rotationMeta, rotation.isAcceptableOrUnknown(data['rotation']!, _rotationMeta));
    }
    if (data.containsKey('fps')) {
      context.handle(_fpsMeta, fps.isAcceptableOrUnknown(data['fps']!, _fpsMeta));
    }
    if (data.containsKey('has_audio')) {
      context.handle(_hasAudioMeta, hasAudio.isAcceptableOrUnknown(data['has_audio']!, _hasAudioMeta));
    }
    if (data.containsKey('is_hdr')) {
      context.handle(_isHdrMeta, isHdr.isAcceptableOrUnknown(data['is_hdr']!, _isHdrMeta));
    }
    if (data.containsKey('recorded_at_ms')) {
      context.handle(_recordedAtMsMeta, recordedAtMs.isAcceptableOrUnknown(data['recorded_at_ms']!, _recordedAtMsMeta));
    }
    if (data.containsKey('size_bytes')) {
      context.handle(_sizeBytesMeta, sizeBytes.isAcceptableOrUnknown(data['size_bytes']!, _sizeBytesMeta));
    }
    if (data.containsKey('thumbnail_path')) {
      context.handle(
        _thumbnailPathMeta,
        thumbnailPath.isAcceptableOrUnknown(data['thumbnail_path']!, _thumbnailPathMeta),
      );
    }
    if (data.containsKey('access_persisted')) {
      context.handle(
        _accessPersistedMeta,
        accessPersisted.isAcceptableOrUnknown(data['access_persisted']!, _accessPersistedMeta),
      );
    }
    if (data.containsKey('is_image')) {
      context.handle(_isImageMeta, isImage.isAcceptableOrUnknown(data['is_image']!, _isImageMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ClipRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ClipRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id'])!,
      position: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}position'])!,
      uri: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}uri'])!,
      displayName: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}display_name']),
      durationMs: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}duration_ms'])!,
      width: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}width'])!,
      height: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}height'])!,
      rotation: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}rotation'])!,
      fps: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}fps'])!,
      hasAudio: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}has_audio'])!,
      isHdr: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_hdr'])!,
      recordedAtMs: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}recorded_at_ms']),
      sizeBytes: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}size_bytes']),
      thumbnailPath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}thumbnail_path']),
      accessPersisted:
          attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}access_persisted'])!,
      isImage: attachedDatabase.typeMapping.read(DriftSqlType.bool, data['${effectivePrefix}is_image'])!,
    );
  }

  @override
  $ClipsTable createAlias(String alias) {
    return $ClipsTable(attachedDatabase, alias);
  }
}

class ClipRow extends DataClass implements Insertable<ClipRow> {
  final String id;
  final String projectId;

  /// 0-based position in the joined video.
  final int position;

  /// content:// URI from the picker (never copied) or an absolute path.
  final String uri;
  final String? displayName;
  final int durationMs;
  final int width;
  final int height;
  final int rotation;
  final double fps;
  final bool hasAudio;
  final bool isHdr;
  final int? recordedAtMs;
  final int? sizeBytes;
  final String? thumbnailPath;

  /// False when the picker gave no lifetime grant: the clip may need to be picked again later.
  final bool accessPersisted;

  /// A still photo, copied into the project as a JPEG; [durationMs] is how long it shows.
  final bool isImage;
  const ClipRow({
    required this.id,
    required this.projectId,
    required this.position,
    required this.uri,
    this.displayName,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.rotation,
    required this.fps,
    required this.hasAudio,
    required this.isHdr,
    this.recordedAtMs,
    this.sizeBytes,
    this.thumbnailPath,
    required this.accessPersisted,
    required this.isImage,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    map['position'] = Variable<int>(position);
    map['uri'] = Variable<String>(uri);
    if (!nullToAbsent || displayName != null) {
      map['display_name'] = Variable<String>(displayName);
    }
    map['duration_ms'] = Variable<int>(durationMs);
    map['width'] = Variable<int>(width);
    map['height'] = Variable<int>(height);
    map['rotation'] = Variable<int>(rotation);
    map['fps'] = Variable<double>(fps);
    map['has_audio'] = Variable<bool>(hasAudio);
    map['is_hdr'] = Variable<bool>(isHdr);
    if (!nullToAbsent || recordedAtMs != null) {
      map['recorded_at_ms'] = Variable<int>(recordedAtMs);
    }
    if (!nullToAbsent || sizeBytes != null) {
      map['size_bytes'] = Variable<int>(sizeBytes);
    }
    if (!nullToAbsent || thumbnailPath != null) {
      map['thumbnail_path'] = Variable<String>(thumbnailPath);
    }
    map['access_persisted'] = Variable<bool>(accessPersisted);
    map['is_image'] = Variable<bool>(isImage);
    return map;
  }

  ClipsCompanion toCompanion(bool nullToAbsent) {
    return ClipsCompanion(
      id: Value(id),
      projectId: Value(projectId),
      position: Value(position),
      uri: Value(uri),
      displayName: displayName == null && nullToAbsent ? const Value.absent() : Value(displayName),
      durationMs: Value(durationMs),
      width: Value(width),
      height: Value(height),
      rotation: Value(rotation),
      fps: Value(fps),
      hasAudio: Value(hasAudio),
      isHdr: Value(isHdr),
      recordedAtMs: recordedAtMs == null && nullToAbsent ? const Value.absent() : Value(recordedAtMs),
      sizeBytes: sizeBytes == null && nullToAbsent ? const Value.absent() : Value(sizeBytes),
      thumbnailPath: thumbnailPath == null && nullToAbsent ? const Value.absent() : Value(thumbnailPath),
      accessPersisted: Value(accessPersisted),
      isImage: Value(isImage),
    );
  }

  factory ClipRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ClipRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      position: serializer.fromJson<int>(json['position']),
      uri: serializer.fromJson<String>(json['uri']),
      displayName: serializer.fromJson<String?>(json['displayName']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      width: serializer.fromJson<int>(json['width']),
      height: serializer.fromJson<int>(json['height']),
      rotation: serializer.fromJson<int>(json['rotation']),
      fps: serializer.fromJson<double>(json['fps']),
      hasAudio: serializer.fromJson<bool>(json['hasAudio']),
      isHdr: serializer.fromJson<bool>(json['isHdr']),
      recordedAtMs: serializer.fromJson<int?>(json['recordedAtMs']),
      sizeBytes: serializer.fromJson<int?>(json['sizeBytes']),
      thumbnailPath: serializer.fromJson<String?>(json['thumbnailPath']),
      accessPersisted: serializer.fromJson<bool>(json['accessPersisted']),
      isImage: serializer.fromJson<bool>(json['isImage']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'position': serializer.toJson<int>(position),
      'uri': serializer.toJson<String>(uri),
      'displayName': serializer.toJson<String?>(displayName),
      'durationMs': serializer.toJson<int>(durationMs),
      'width': serializer.toJson<int>(width),
      'height': serializer.toJson<int>(height),
      'rotation': serializer.toJson<int>(rotation),
      'fps': serializer.toJson<double>(fps),
      'hasAudio': serializer.toJson<bool>(hasAudio),
      'isHdr': serializer.toJson<bool>(isHdr),
      'recordedAtMs': serializer.toJson<int?>(recordedAtMs),
      'sizeBytes': serializer.toJson<int?>(sizeBytes),
      'thumbnailPath': serializer.toJson<String?>(thumbnailPath),
      'accessPersisted': serializer.toJson<bool>(accessPersisted),
      'isImage': serializer.toJson<bool>(isImage),
    };
  }

  ClipRow copyWith({
    String? id,
    String? projectId,
    int? position,
    String? uri,
    Value<String?> displayName = const Value.absent(),
    int? durationMs,
    int? width,
    int? height,
    int? rotation,
    double? fps,
    bool? hasAudio,
    bool? isHdr,
    Value<int?> recordedAtMs = const Value.absent(),
    Value<int?> sizeBytes = const Value.absent(),
    Value<String?> thumbnailPath = const Value.absent(),
    bool? accessPersisted,
    bool? isImage,
  }) => ClipRow(
    id: id ?? this.id,
    projectId: projectId ?? this.projectId,
    position: position ?? this.position,
    uri: uri ?? this.uri,
    displayName: displayName.present ? displayName.value : this.displayName,
    durationMs: durationMs ?? this.durationMs,
    width: width ?? this.width,
    height: height ?? this.height,
    rotation: rotation ?? this.rotation,
    fps: fps ?? this.fps,
    hasAudio: hasAudio ?? this.hasAudio,
    isHdr: isHdr ?? this.isHdr,
    recordedAtMs: recordedAtMs.present ? recordedAtMs.value : this.recordedAtMs,
    sizeBytes: sizeBytes.present ? sizeBytes.value : this.sizeBytes,
    thumbnailPath: thumbnailPath.present ? thumbnailPath.value : this.thumbnailPath,
    accessPersisted: accessPersisted ?? this.accessPersisted,
    isImage: isImage ?? this.isImage,
  );
  ClipRow copyWithCompanion(ClipsCompanion data) {
    return ClipRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      position: data.position.present ? data.position.value : this.position,
      uri: data.uri.present ? data.uri.value : this.uri,
      displayName: data.displayName.present ? data.displayName.value : this.displayName,
      durationMs: data.durationMs.present ? data.durationMs.value : this.durationMs,
      width: data.width.present ? data.width.value : this.width,
      height: data.height.present ? data.height.value : this.height,
      rotation: data.rotation.present ? data.rotation.value : this.rotation,
      fps: data.fps.present ? data.fps.value : this.fps,
      hasAudio: data.hasAudio.present ? data.hasAudio.value : this.hasAudio,
      isHdr: data.isHdr.present ? data.isHdr.value : this.isHdr,
      recordedAtMs: data.recordedAtMs.present ? data.recordedAtMs.value : this.recordedAtMs,
      sizeBytes: data.sizeBytes.present ? data.sizeBytes.value : this.sizeBytes,
      thumbnailPath: data.thumbnailPath.present ? data.thumbnailPath.value : this.thumbnailPath,
      accessPersisted: data.accessPersisted.present ? data.accessPersisted.value : this.accessPersisted,
      isImage: data.isImage.present ? data.isImage.value : this.isImage,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ClipRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('position: $position, ')
          ..write('uri: $uri, ')
          ..write('displayName: $displayName, ')
          ..write('durationMs: $durationMs, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('rotation: $rotation, ')
          ..write('fps: $fps, ')
          ..write('hasAudio: $hasAudio, ')
          ..write('isHdr: $isHdr, ')
          ..write('recordedAtMs: $recordedAtMs, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('thumbnailPath: $thumbnailPath, ')
          ..write('accessPersisted: $accessPersisted, ')
          ..write('isImage: $isImage')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    projectId,
    position,
    uri,
    displayName,
    durationMs,
    width,
    height,
    rotation,
    fps,
    hasAudio,
    isHdr,
    recordedAtMs,
    sizeBytes,
    thumbnailPath,
    accessPersisted,
    isImage,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ClipRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.position == this.position &&
          other.uri == this.uri &&
          other.displayName == this.displayName &&
          other.durationMs == this.durationMs &&
          other.width == this.width &&
          other.height == this.height &&
          other.rotation == this.rotation &&
          other.fps == this.fps &&
          other.hasAudio == this.hasAudio &&
          other.isHdr == this.isHdr &&
          other.recordedAtMs == this.recordedAtMs &&
          other.sizeBytes == this.sizeBytes &&
          other.thumbnailPath == this.thumbnailPath &&
          other.accessPersisted == this.accessPersisted &&
          other.isImage == this.isImage);
}

class ClipsCompanion extends UpdateCompanion<ClipRow> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<int> position;
  final Value<String> uri;
  final Value<String?> displayName;
  final Value<int> durationMs;
  final Value<int> width;
  final Value<int> height;
  final Value<int> rotation;
  final Value<double> fps;
  final Value<bool> hasAudio;
  final Value<bool> isHdr;
  final Value<int?> recordedAtMs;
  final Value<int?> sizeBytes;
  final Value<String?> thumbnailPath;
  final Value<bool> accessPersisted;
  final Value<bool> isImage;
  final Value<int> rowid;
  const ClipsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.position = const Value.absent(),
    this.uri = const Value.absent(),
    this.displayName = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.rotation = const Value.absent(),
    this.fps = const Value.absent(),
    this.hasAudio = const Value.absent(),
    this.isHdr = const Value.absent(),
    this.recordedAtMs = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.thumbnailPath = const Value.absent(),
    this.accessPersisted = const Value.absent(),
    this.isImage = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ClipsCompanion.insert({
    required String id,
    required String projectId,
    required int position,
    required String uri,
    this.displayName = const Value.absent(),
    required int durationMs,
    required int width,
    required int height,
    this.rotation = const Value.absent(),
    this.fps = const Value.absent(),
    this.hasAudio = const Value.absent(),
    this.isHdr = const Value.absent(),
    this.recordedAtMs = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.thumbnailPath = const Value.absent(),
    this.accessPersisted = const Value.absent(),
    this.isImage = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       position = Value(position),
       uri = Value(uri),
       durationMs = Value(durationMs),
       width = Value(width),
       height = Value(height);
  static Insertable<ClipRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<int>? position,
    Expression<String>? uri,
    Expression<String>? displayName,
    Expression<int>? durationMs,
    Expression<int>? width,
    Expression<int>? height,
    Expression<int>? rotation,
    Expression<double>? fps,
    Expression<bool>? hasAudio,
    Expression<bool>? isHdr,
    Expression<int>? recordedAtMs,
    Expression<int>? sizeBytes,
    Expression<String>? thumbnailPath,
    Expression<bool>? accessPersisted,
    Expression<bool>? isImage,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (position != null) 'position': position,
      if (uri != null) 'uri': uri,
      if (displayName != null) 'display_name': displayName,
      if (durationMs != null) 'duration_ms': durationMs,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (rotation != null) 'rotation': rotation,
      if (fps != null) 'fps': fps,
      if (hasAudio != null) 'has_audio': hasAudio,
      if (isHdr != null) 'is_hdr': isHdr,
      if (recordedAtMs != null) 'recorded_at_ms': recordedAtMs,
      if (sizeBytes != null) 'size_bytes': sizeBytes,
      if (thumbnailPath != null) 'thumbnail_path': thumbnailPath,
      if (accessPersisted != null) 'access_persisted': accessPersisted,
      if (isImage != null) 'is_image': isImage,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ClipsCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<int>? position,
    Value<String>? uri,
    Value<String?>? displayName,
    Value<int>? durationMs,
    Value<int>? width,
    Value<int>? height,
    Value<int>? rotation,
    Value<double>? fps,
    Value<bool>? hasAudio,
    Value<bool>? isHdr,
    Value<int?>? recordedAtMs,
    Value<int?>? sizeBytes,
    Value<String?>? thumbnailPath,
    Value<bool>? accessPersisted,
    Value<bool>? isImage,
    Value<int>? rowid,
  }) {
    return ClipsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      position: position ?? this.position,
      uri: uri ?? this.uri,
      displayName: displayName ?? this.displayName,
      durationMs: durationMs ?? this.durationMs,
      width: width ?? this.width,
      height: height ?? this.height,
      rotation: rotation ?? this.rotation,
      fps: fps ?? this.fps,
      hasAudio: hasAudio ?? this.hasAudio,
      isHdr: isHdr ?? this.isHdr,
      recordedAtMs: recordedAtMs ?? this.recordedAtMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      accessPersisted: accessPersisted ?? this.accessPersisted,
      isImage: isImage ?? this.isImage,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (uri.present) {
      map['uri'] = Variable<String>(uri.value);
    }
    if (displayName.present) {
      map['display_name'] = Variable<String>(displayName.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (width.present) {
      map['width'] = Variable<int>(width.value);
    }
    if (height.present) {
      map['height'] = Variable<int>(height.value);
    }
    if (rotation.present) {
      map['rotation'] = Variable<int>(rotation.value);
    }
    if (fps.present) {
      map['fps'] = Variable<double>(fps.value);
    }
    if (hasAudio.present) {
      map['has_audio'] = Variable<bool>(hasAudio.value);
    }
    if (isHdr.present) {
      map['is_hdr'] = Variable<bool>(isHdr.value);
    }
    if (recordedAtMs.present) {
      map['recorded_at_ms'] = Variable<int>(recordedAtMs.value);
    }
    if (sizeBytes.present) {
      map['size_bytes'] = Variable<int>(sizeBytes.value);
    }
    if (thumbnailPath.present) {
      map['thumbnail_path'] = Variable<String>(thumbnailPath.value);
    }
    if (accessPersisted.present) {
      map['access_persisted'] = Variable<bool>(accessPersisted.value);
    }
    if (isImage.present) {
      map['is_image'] = Variable<bool>(isImage.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ClipsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('position: $position, ')
          ..write('uri: $uri, ')
          ..write('displayName: $displayName, ')
          ..write('durationMs: $durationMs, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('rotation: $rotation, ')
          ..write('fps: $fps, ')
          ..write('hasAudio: $hasAudio, ')
          ..write('isHdr: $isHdr, ')
          ..write('recordedAtMs: $recordedAtMs, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('thumbnailPath: $thumbnailPath, ')
          ..write('accessPersisted: $accessPersisted, ')
          ..write('isImage: $isImage, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AnalysisResultsTable extends AnalysisResults with TableInfo<$AnalysisResultsTable, AnalysisResultRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AnalysisResultsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES projects (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _clipIdMeta = const VerificationMeta('clipId');
  @override
  late final GeneratedColumn<String> clipId = GeneratedColumn<String>(
    'clip_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES clips (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _provenanceMeta = const VerificationMeta('provenance');
  @override
  late final GeneratedColumn<String> provenance = GeneratedColumn<String>(
    'provenance',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, projectId, clipId, kind, json, provenance, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'analysis_results';
  @override
  VerificationContext validateIntegrity(Insertable<AnalysisResultRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('clip_id')) {
      context.handle(_clipIdMeta, clipId.isAcceptableOrUnknown(data['clip_id']!, _clipIdMeta));
    }
    if (data.containsKey('kind')) {
      context.handle(_kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('json')) {
      context.handle(_jsonMeta, json.isAcceptableOrUnknown(data['json']!, _jsonMeta));
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('provenance')) {
      context.handle(_provenanceMeta, provenance.isAcceptableOrUnknown(data['provenance']!, _provenanceMeta));
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AnalysisResultRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AnalysisResultRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id'])!,
      clipId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}clip_id']),
      kind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      json: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}json'])!,
      provenance: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}provenance']),
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $AnalysisResultsTable createAlias(String alias) {
    return $AnalysisResultsTable(attachedDatabase, alias);
  }
}

class AnalysisResultRow extends DataClass implements Insertable<AnalysisResultRow> {
  final String id;
  final String projectId;
  final String? clipId;
  final String kind;
  final String json;
  final String? provenance;
  final DateTime createdAt;
  const AnalysisResultRow({
    required this.id,
    required this.projectId,
    this.clipId,
    required this.kind,
    required this.json,
    this.provenance,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    if (!nullToAbsent || clipId != null) {
      map['clip_id'] = Variable<String>(clipId);
    }
    map['kind'] = Variable<String>(kind);
    map['json'] = Variable<String>(json);
    if (!nullToAbsent || provenance != null) {
      map['provenance'] = Variable<String>(provenance);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  AnalysisResultsCompanion toCompanion(bool nullToAbsent) {
    return AnalysisResultsCompanion(
      id: Value(id),
      projectId: Value(projectId),
      clipId: clipId == null && nullToAbsent ? const Value.absent() : Value(clipId),
      kind: Value(kind),
      json: Value(json),
      provenance: provenance == null && nullToAbsent ? const Value.absent() : Value(provenance),
      createdAt: Value(createdAt),
    );
  }

  factory AnalysisResultRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AnalysisResultRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      clipId: serializer.fromJson<String?>(json['clipId']),
      kind: serializer.fromJson<String>(json['kind']),
      json: serializer.fromJson<String>(json['json']),
      provenance: serializer.fromJson<String?>(json['provenance']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'clipId': serializer.toJson<String?>(clipId),
      'kind': serializer.toJson<String>(kind),
      'json': serializer.toJson<String>(json),
      'provenance': serializer.toJson<String?>(provenance),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  AnalysisResultRow copyWith({
    String? id,
    String? projectId,
    Value<String?> clipId = const Value.absent(),
    String? kind,
    String? json,
    Value<String?> provenance = const Value.absent(),
    DateTime? createdAt,
  }) => AnalysisResultRow(
    id: id ?? this.id,
    projectId: projectId ?? this.projectId,
    clipId: clipId.present ? clipId.value : this.clipId,
    kind: kind ?? this.kind,
    json: json ?? this.json,
    provenance: provenance.present ? provenance.value : this.provenance,
    createdAt: createdAt ?? this.createdAt,
  );
  AnalysisResultRow copyWithCompanion(AnalysisResultsCompanion data) {
    return AnalysisResultRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      clipId: data.clipId.present ? data.clipId.value : this.clipId,
      kind: data.kind.present ? data.kind.value : this.kind,
      json: data.json.present ? data.json.value : this.json,
      provenance: data.provenance.present ? data.provenance.value : this.provenance,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AnalysisResultRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('clipId: $clipId, ')
          ..write('kind: $kind, ')
          ..write('json: $json, ')
          ..write('provenance: $provenance, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, projectId, clipId, kind, json, provenance, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AnalysisResultRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.clipId == this.clipId &&
          other.kind == this.kind &&
          other.json == this.json &&
          other.provenance == this.provenance &&
          other.createdAt == this.createdAt);
}

class AnalysisResultsCompanion extends UpdateCompanion<AnalysisResultRow> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<String?> clipId;
  final Value<String> kind;
  final Value<String> json;
  final Value<String?> provenance;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const AnalysisResultsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.clipId = const Value.absent(),
    this.kind = const Value.absent(),
    this.json = const Value.absent(),
    this.provenance = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AnalysisResultsCompanion.insert({
    required String id,
    required String projectId,
    this.clipId = const Value.absent(),
    required String kind,
    required String json,
    this.provenance = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       kind = Value(kind),
       json = Value(json),
       createdAt = Value(createdAt);
  static Insertable<AnalysisResultRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? clipId,
    Expression<String>? kind,
    Expression<String>? json,
    Expression<String>? provenance,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (clipId != null) 'clip_id': clipId,
      if (kind != null) 'kind': kind,
      if (json != null) 'json': json,
      if (provenance != null) 'provenance': provenance,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AnalysisResultsCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<String?>? clipId,
    Value<String>? kind,
    Value<String>? json,
    Value<String?>? provenance,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return AnalysisResultsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      clipId: clipId ?? this.clipId,
      kind: kind ?? this.kind,
      json: json ?? this.json,
      provenance: provenance ?? this.provenance,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (clipId.present) {
      map['clip_id'] = Variable<String>(clipId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (provenance.present) {
      map['provenance'] = Variable<String>(provenance.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AnalysisResultsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('clipId: $clipId, ')
          ..write('kind: $kind, ')
          ..write('json: $json, ')
          ..write('provenance: $provenance, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SuggestionsTable extends Suggestions with TableInfo<$SuggestionsTable, SuggestionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SuggestionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES projects (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _clipIdMeta = const VerificationMeta('clipId');
  @override
  late final GeneratedColumn<String> clipId = GeneratedColumn<String>(
    'clip_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES clips (id) ON DELETE CASCADE'),
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _startSecondsMeta = const VerificationMeta('startSeconds');
  @override
  late final GeneratedColumn<double> startSeconds = GeneratedColumn<double>(
    'start_seconds',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _endSecondsMeta = const VerificationMeta('endSeconds');
  @override
  late final GeneratedColumn<double> endSeconds = GeneratedColumn<double>(
    'end_seconds',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadMeta = const VerificationMeta('payload');
  @override
  late final GeneratedColumn<String> payload = GeneratedColumn<String>(
    'payload',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('{}'),
  );
  static const VerificationMeta _confidenceMeta = const VerificationMeta('confidence');
  @override
  late final GeneratedColumn<double> confidence = GeneratedColumn<double>(
    'confidence',
    aliasedName,
    true,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reasonMeta = const VerificationMeta('reason');
  @override
  late final GeneratedColumn<String> reason = GeneratedColumn<String>(
    'reason',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('default'),
  );
  static const VerificationMeta _provenanceMeta = const VerificationMeta('provenance');
  @override
  late final GeneratedColumn<String> provenance = GeneratedColumn<String>(
    'provenance',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    clipId,
    kind,
    startSeconds,
    endSeconds,
    payload,
    confidence,
    reason,
    status,
    provenance,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'suggestions';
  @override
  VerificationContext validateIntegrity(Insertable<SuggestionRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('clip_id')) {
      context.handle(_clipIdMeta, clipId.isAcceptableOrUnknown(data['clip_id']!, _clipIdMeta));
    }
    if (data.containsKey('kind')) {
      context.handle(_kindMeta, kind.isAcceptableOrUnknown(data['kind']!, _kindMeta));
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('start_seconds')) {
      context.handle(_startSecondsMeta, startSeconds.isAcceptableOrUnknown(data['start_seconds']!, _startSecondsMeta));
    } else if (isInserting) {
      context.missing(_startSecondsMeta);
    }
    if (data.containsKey('end_seconds')) {
      context.handle(_endSecondsMeta, endSeconds.isAcceptableOrUnknown(data['end_seconds']!, _endSecondsMeta));
    } else if (isInserting) {
      context.missing(_endSecondsMeta);
    }
    if (data.containsKey('payload')) {
      context.handle(_payloadMeta, payload.isAcceptableOrUnknown(data['payload']!, _payloadMeta));
    }
    if (data.containsKey('confidence')) {
      context.handle(_confidenceMeta, confidence.isAcceptableOrUnknown(data['confidence']!, _confidenceMeta));
    }
    if (data.containsKey('reason')) {
      context.handle(_reasonMeta, reason.isAcceptableOrUnknown(data['reason']!, _reasonMeta));
    }
    if (data.containsKey('status')) {
      context.handle(_statusMeta, status.isAcceptableOrUnknown(data['status']!, _statusMeta));
    }
    if (data.containsKey('provenance')) {
      context.handle(_provenanceMeta, provenance.isAcceptableOrUnknown(data['provenance']!, _provenanceMeta));
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SuggestionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SuggestionRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id'])!,
      clipId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}clip_id']),
      kind: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}kind'])!,
      startSeconds: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}start_seconds'])!,
      endSeconds: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}end_seconds'])!,
      payload: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}payload'])!,
      confidence: attachedDatabase.typeMapping.read(DriftSqlType.double, data['${effectivePrefix}confidence']),
      reason: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}reason']),
      status: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}status'])!,
      provenance: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}provenance']),
    );
  }

  @override
  $SuggestionsTable createAlias(String alias) {
    return $SuggestionsTable(attachedDatabase, alias);
  }
}

class SuggestionRow extends DataClass implements Insertable<SuggestionRow> {
  final String id;
  final String projectId;
  final String? clipId;

  /// cut.silence, cut.filler, cut.retake, cut.offtopic, subtitle, caption, image, music, zoom
  final String kind;
  final double startSeconds;
  final double endSeconds;
  final String payload;
  final double? confidence;
  final String? reason;

  /// 'default' follows the category switch; 'on' / 'off' override it.
  final String status;
  final String? provenance;
  const SuggestionRow({
    required this.id,
    required this.projectId,
    this.clipId,
    required this.kind,
    required this.startSeconds,
    required this.endSeconds,
    required this.payload,
    this.confidence,
    this.reason,
    required this.status,
    this.provenance,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['project_id'] = Variable<String>(projectId);
    if (!nullToAbsent || clipId != null) {
      map['clip_id'] = Variable<String>(clipId);
    }
    map['kind'] = Variable<String>(kind);
    map['start_seconds'] = Variable<double>(startSeconds);
    map['end_seconds'] = Variable<double>(endSeconds);
    map['payload'] = Variable<String>(payload);
    if (!nullToAbsent || confidence != null) {
      map['confidence'] = Variable<double>(confidence);
    }
    if (!nullToAbsent || reason != null) {
      map['reason'] = Variable<String>(reason);
    }
    map['status'] = Variable<String>(status);
    if (!nullToAbsent || provenance != null) {
      map['provenance'] = Variable<String>(provenance);
    }
    return map;
  }

  SuggestionsCompanion toCompanion(bool nullToAbsent) {
    return SuggestionsCompanion(
      id: Value(id),
      projectId: Value(projectId),
      clipId: clipId == null && nullToAbsent ? const Value.absent() : Value(clipId),
      kind: Value(kind),
      startSeconds: Value(startSeconds),
      endSeconds: Value(endSeconds),
      payload: Value(payload),
      confidence: confidence == null && nullToAbsent ? const Value.absent() : Value(confidence),
      reason: reason == null && nullToAbsent ? const Value.absent() : Value(reason),
      status: Value(status),
      provenance: provenance == null && nullToAbsent ? const Value.absent() : Value(provenance),
    );
  }

  factory SuggestionRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SuggestionRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String>(json['projectId']),
      clipId: serializer.fromJson<String?>(json['clipId']),
      kind: serializer.fromJson<String>(json['kind']),
      startSeconds: serializer.fromJson<double>(json['startSeconds']),
      endSeconds: serializer.fromJson<double>(json['endSeconds']),
      payload: serializer.fromJson<String>(json['payload']),
      confidence: serializer.fromJson<double?>(json['confidence']),
      reason: serializer.fromJson<String?>(json['reason']),
      status: serializer.fromJson<String>(json['status']),
      provenance: serializer.fromJson<String?>(json['provenance']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String>(projectId),
      'clipId': serializer.toJson<String?>(clipId),
      'kind': serializer.toJson<String>(kind),
      'startSeconds': serializer.toJson<double>(startSeconds),
      'endSeconds': serializer.toJson<double>(endSeconds),
      'payload': serializer.toJson<String>(payload),
      'confidence': serializer.toJson<double?>(confidence),
      'reason': serializer.toJson<String?>(reason),
      'status': serializer.toJson<String>(status),
      'provenance': serializer.toJson<String?>(provenance),
    };
  }

  SuggestionRow copyWith({
    String? id,
    String? projectId,
    Value<String?> clipId = const Value.absent(),
    String? kind,
    double? startSeconds,
    double? endSeconds,
    String? payload,
    Value<double?> confidence = const Value.absent(),
    Value<String?> reason = const Value.absent(),
    String? status,
    Value<String?> provenance = const Value.absent(),
  }) => SuggestionRow(
    id: id ?? this.id,
    projectId: projectId ?? this.projectId,
    clipId: clipId.present ? clipId.value : this.clipId,
    kind: kind ?? this.kind,
    startSeconds: startSeconds ?? this.startSeconds,
    endSeconds: endSeconds ?? this.endSeconds,
    payload: payload ?? this.payload,
    confidence: confidence.present ? confidence.value : this.confidence,
    reason: reason.present ? reason.value : this.reason,
    status: status ?? this.status,
    provenance: provenance.present ? provenance.value : this.provenance,
  );
  SuggestionRow copyWithCompanion(SuggestionsCompanion data) {
    return SuggestionRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      clipId: data.clipId.present ? data.clipId.value : this.clipId,
      kind: data.kind.present ? data.kind.value : this.kind,
      startSeconds: data.startSeconds.present ? data.startSeconds.value : this.startSeconds,
      endSeconds: data.endSeconds.present ? data.endSeconds.value : this.endSeconds,
      payload: data.payload.present ? data.payload.value : this.payload,
      confidence: data.confidence.present ? data.confidence.value : this.confidence,
      reason: data.reason.present ? data.reason.value : this.reason,
      status: data.status.present ? data.status.value : this.status,
      provenance: data.provenance.present ? data.provenance.value : this.provenance,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SuggestionRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('clipId: $clipId, ')
          ..write('kind: $kind, ')
          ..write('startSeconds: $startSeconds, ')
          ..write('endSeconds: $endSeconds, ')
          ..write('payload: $payload, ')
          ..write('confidence: $confidence, ')
          ..write('reason: $reason, ')
          ..write('status: $status, ')
          ..write('provenance: $provenance')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    projectId,
    clipId,
    kind,
    startSeconds,
    endSeconds,
    payload,
    confidence,
    reason,
    status,
    provenance,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SuggestionRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.clipId == this.clipId &&
          other.kind == this.kind &&
          other.startSeconds == this.startSeconds &&
          other.endSeconds == this.endSeconds &&
          other.payload == this.payload &&
          other.confidence == this.confidence &&
          other.reason == this.reason &&
          other.status == this.status &&
          other.provenance == this.provenance);
}

class SuggestionsCompanion extends UpdateCompanion<SuggestionRow> {
  final Value<String> id;
  final Value<String> projectId;
  final Value<String?> clipId;
  final Value<String> kind;
  final Value<double> startSeconds;
  final Value<double> endSeconds;
  final Value<String> payload;
  final Value<double?> confidence;
  final Value<String?> reason;
  final Value<String> status;
  final Value<String?> provenance;
  final Value<int> rowid;
  const SuggestionsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.clipId = const Value.absent(),
    this.kind = const Value.absent(),
    this.startSeconds = const Value.absent(),
    this.endSeconds = const Value.absent(),
    this.payload = const Value.absent(),
    this.confidence = const Value.absent(),
    this.reason = const Value.absent(),
    this.status = const Value.absent(),
    this.provenance = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SuggestionsCompanion.insert({
    required String id,
    required String projectId,
    this.clipId = const Value.absent(),
    required String kind,
    required double startSeconds,
    required double endSeconds,
    this.payload = const Value.absent(),
    this.confidence = const Value.absent(),
    this.reason = const Value.absent(),
    this.status = const Value.absent(),
    this.provenance = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       projectId = Value(projectId),
       kind = Value(kind),
       startSeconds = Value(startSeconds),
       endSeconds = Value(endSeconds);
  static Insertable<SuggestionRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? clipId,
    Expression<String>? kind,
    Expression<double>? startSeconds,
    Expression<double>? endSeconds,
    Expression<String>? payload,
    Expression<double>? confidence,
    Expression<String>? reason,
    Expression<String>? status,
    Expression<String>? provenance,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (clipId != null) 'clip_id': clipId,
      if (kind != null) 'kind': kind,
      if (startSeconds != null) 'start_seconds': startSeconds,
      if (endSeconds != null) 'end_seconds': endSeconds,
      if (payload != null) 'payload': payload,
      if (confidence != null) 'confidence': confidence,
      if (reason != null) 'reason': reason,
      if (status != null) 'status': status,
      if (provenance != null) 'provenance': provenance,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SuggestionsCompanion copyWith({
    Value<String>? id,
    Value<String>? projectId,
    Value<String?>? clipId,
    Value<String>? kind,
    Value<double>? startSeconds,
    Value<double>? endSeconds,
    Value<String>? payload,
    Value<double?>? confidence,
    Value<String?>? reason,
    Value<String>? status,
    Value<String?>? provenance,
    Value<int>? rowid,
  }) {
    return SuggestionsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      clipId: clipId ?? this.clipId,
      kind: kind ?? this.kind,
      startSeconds: startSeconds ?? this.startSeconds,
      endSeconds: endSeconds ?? this.endSeconds,
      payload: payload ?? this.payload,
      confidence: confidence ?? this.confidence,
      reason: reason ?? this.reason,
      status: status ?? this.status,
      provenance: provenance ?? this.provenance,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (clipId.present) {
      map['clip_id'] = Variable<String>(clipId.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (startSeconds.present) {
      map['start_seconds'] = Variable<double>(startSeconds.value);
    }
    if (endSeconds.present) {
      map['end_seconds'] = Variable<double>(endSeconds.value);
    }
    if (payload.present) {
      map['payload'] = Variable<String>(payload.value);
    }
    if (confidence.present) {
      map['confidence'] = Variable<double>(confidence.value);
    }
    if (reason.present) {
      map['reason'] = Variable<String>(reason.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (provenance.present) {
      map['provenance'] = Variable<String>(provenance.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SuggestionsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('clipId: $clipId, ')
          ..write('kind: $kind, ')
          ..write('startSeconds: $startSeconds, ')
          ..write('endSeconds: $endSeconds, ')
          ..write('payload: $payload, ')
          ..write('confidence: $confidence, ')
          ..write('reason: $reason, ')
          ..write('status: $status, ')
          ..write('provenance: $provenance, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EditDocsTable extends EditDocs with TableInfo<$EditDocsTable, EditDocRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EditDocsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta('updatedAt');
  @override
  late final GeneratedColumn<DateTime> updatedAt = GeneratedColumn<DateTime>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [projectId, json, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'edit_docs';
  @override
  VerificationContext validateIntegrity(Insertable<EditDocRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    } else if (isInserting) {
      context.missing(_projectIdMeta);
    }
    if (data.containsKey('json')) {
      context.handle(_jsonMeta, json.isAcceptableOrUnknown(data['json']!, _jsonMeta));
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(_updatedAtMeta, updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta));
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {projectId};
  @override
  EditDocRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EditDocRow(
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id'])!,
      json: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}json'])!,
      updatedAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}updated_at'])!,
    );
  }

  @override
  $EditDocsTable createAlias(String alias) {
    return $EditDocsTable(attachedDatabase, alias);
  }
}

class EditDocRow extends DataClass implements Insertable<EditDocRow> {
  final String projectId;
  final String json;
  final DateTime updatedAt;
  const EditDocRow({required this.projectId, required this.json, required this.updatedAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['project_id'] = Variable<String>(projectId);
    map['json'] = Variable<String>(json);
    map['updated_at'] = Variable<DateTime>(updatedAt);
    return map;
  }

  EditDocsCompanion toCompanion(bool nullToAbsent) {
    return EditDocsCompanion(projectId: Value(projectId), json: Value(json), updatedAt: Value(updatedAt));
  }

  factory EditDocRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EditDocRow(
      projectId: serializer.fromJson<String>(json['projectId']),
      json: serializer.fromJson<String>(json['json']),
      updatedAt: serializer.fromJson<DateTime>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'projectId': serializer.toJson<String>(projectId),
      'json': serializer.toJson<String>(json),
      'updatedAt': serializer.toJson<DateTime>(updatedAt),
    };
  }

  EditDocRow copyWith({String? projectId, String? json, DateTime? updatedAt}) => EditDocRow(
    projectId: projectId ?? this.projectId,
    json: json ?? this.json,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  EditDocRow copyWithCompanion(EditDocsCompanion data) {
    return EditDocRow(
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      json: data.json.present ? data.json.value : this.json,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EditDocRow(')
          ..write('projectId: $projectId, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(projectId, json, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EditDocRow &&
          other.projectId == this.projectId &&
          other.json == this.json &&
          other.updatedAt == this.updatedAt);
}

class EditDocsCompanion extends UpdateCompanion<EditDocRow> {
  final Value<String> projectId;
  final Value<String> json;
  final Value<DateTime> updatedAt;
  final Value<int> rowid;
  const EditDocsCompanion({
    this.projectId = const Value.absent(),
    this.json = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EditDocsCompanion.insert({
    required String projectId,
    required String json,
    required DateTime updatedAt,
    this.rowid = const Value.absent(),
  }) : projectId = Value(projectId),
       json = Value(json),
       updatedAt = Value(updatedAt);
  static Insertable<EditDocRow> custom({
    Expression<String>? projectId,
    Expression<String>? json,
    Expression<DateTime>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (projectId != null) 'project_id': projectId,
      if (json != null) 'json': json,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EditDocsCompanion copyWith({
    Value<String>? projectId,
    Value<String>? json,
    Value<DateTime>? updatedAt,
    Value<int>? rowid,
  }) {
    return EditDocsCompanion(
      projectId: projectId ?? this.projectId,
      json: json ?? this.json,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<DateTime>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EditDocsCompanion(')
          ..write('projectId: $projectId, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ExportsTable extends Exports with TableInfo<$ExportsTable, ExportRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExportsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _projectIdMeta = const VerificationMeta('projectId');
  @override
  late final GeneratedColumn<String> projectId = GeneratedColumn<String>(
    'project_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('REFERENCES projects (id) ON DELETE SET NULL'),
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _pathMeta = const VerificationMeta('path');
  @override
  late final GeneratedColumn<String> path = GeneratedColumn<String>(
    'path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _galleryUriMeta = const VerificationMeta('galleryUri');
  @override
  late final GeneratedColumn<String> galleryUri = GeneratedColumn<String>(
    'gallery_uri',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta('durationMs');
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sizeBytesMeta = const VerificationMeta('sizeBytes');
  @override
  late final GeneratedColumn<int> sizeBytes = GeneratedColumn<int>(
    'size_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _widthMeta = const VerificationMeta('width');
  @override
  late final GeneratedColumn<int> width = GeneratedColumn<int>(
    'width',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _heightMeta = const VerificationMeta('height');
  @override
  late final GeneratedColumn<int> height = GeneratedColumn<int>(
    'height',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _thumbnailPathMeta = const VerificationMeta('thumbnailPath');
  @override
  late final GeneratedColumn<String> thumbnailPath = GeneratedColumn<String>(
    'thumbnail_path',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    projectId,
    title,
    path,
    galleryUri,
    durationMs,
    sizeBytes,
    width,
    height,
    thumbnailPath,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'exports';
  @override
  VerificationContext validateIntegrity(Insertable<ExportRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('project_id')) {
      context.handle(_projectIdMeta, projectId.isAcceptableOrUnknown(data['project_id']!, _projectIdMeta));
    }
    if (data.containsKey('title')) {
      context.handle(_titleMeta, title.isAcceptableOrUnknown(data['title']!, _titleMeta));
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('path')) {
      context.handle(_pathMeta, path.isAcceptableOrUnknown(data['path']!, _pathMeta));
    } else if (isInserting) {
      context.missing(_pathMeta);
    }
    if (data.containsKey('gallery_uri')) {
      context.handle(_galleryUriMeta, galleryUri.isAcceptableOrUnknown(data['gallery_uri']!, _galleryUriMeta));
    }
    if (data.containsKey('duration_ms')) {
      context.handle(_durationMsMeta, durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta));
    } else if (isInserting) {
      context.missing(_durationMsMeta);
    }
    if (data.containsKey('size_bytes')) {
      context.handle(_sizeBytesMeta, sizeBytes.isAcceptableOrUnknown(data['size_bytes']!, _sizeBytesMeta));
    } else if (isInserting) {
      context.missing(_sizeBytesMeta);
    }
    if (data.containsKey('width')) {
      context.handle(_widthMeta, width.isAcceptableOrUnknown(data['width']!, _widthMeta));
    } else if (isInserting) {
      context.missing(_widthMeta);
    }
    if (data.containsKey('height')) {
      context.handle(_heightMeta, height.isAcceptableOrUnknown(data['height']!, _heightMeta));
    } else if (isInserting) {
      context.missing(_heightMeta);
    }
    if (data.containsKey('thumbnail_path')) {
      context.handle(
        _thumbnailPathMeta,
        thumbnailPath.isAcceptableOrUnknown(data['thumbnail_path']!, _thumbnailPathMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ExportRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ExportRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      projectId: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}project_id']),
      title: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}title'])!,
      path: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}path'])!,
      galleryUri: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}gallery_uri']),
      durationMs: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}duration_ms'])!,
      sizeBytes: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}size_bytes'])!,
      width: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}width'])!,
      height: attachedDatabase.typeMapping.read(DriftSqlType.int, data['${effectivePrefix}height'])!,
      thumbnailPath: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}thumbnail_path']),
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $ExportsTable createAlias(String alias) {
    return $ExportsTable(attachedDatabase, alias);
  }
}

class ExportRow extends DataClass implements Insertable<ExportRow> {
  final String id;
  final String? projectId;
  final String title;
  final String path;
  final String? galleryUri;
  final int durationMs;
  final int sizeBytes;
  final int width;
  final int height;
  final String? thumbnailPath;
  final DateTime createdAt;
  const ExportRow({
    required this.id,
    this.projectId,
    required this.title,
    required this.path,
    this.galleryUri,
    required this.durationMs,
    required this.sizeBytes,
    required this.width,
    required this.height,
    this.thumbnailPath,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    if (!nullToAbsent || projectId != null) {
      map['project_id'] = Variable<String>(projectId);
    }
    map['title'] = Variable<String>(title);
    map['path'] = Variable<String>(path);
    if (!nullToAbsent || galleryUri != null) {
      map['gallery_uri'] = Variable<String>(galleryUri);
    }
    map['duration_ms'] = Variable<int>(durationMs);
    map['size_bytes'] = Variable<int>(sizeBytes);
    map['width'] = Variable<int>(width);
    map['height'] = Variable<int>(height);
    if (!nullToAbsent || thumbnailPath != null) {
      map['thumbnail_path'] = Variable<String>(thumbnailPath);
    }
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  ExportsCompanion toCompanion(bool nullToAbsent) {
    return ExportsCompanion(
      id: Value(id),
      projectId: projectId == null && nullToAbsent ? const Value.absent() : Value(projectId),
      title: Value(title),
      path: Value(path),
      galleryUri: galleryUri == null && nullToAbsent ? const Value.absent() : Value(galleryUri),
      durationMs: Value(durationMs),
      sizeBytes: Value(sizeBytes),
      width: Value(width),
      height: Value(height),
      thumbnailPath: thumbnailPath == null && nullToAbsent ? const Value.absent() : Value(thumbnailPath),
      createdAt: Value(createdAt),
    );
  }

  factory ExportRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ExportRow(
      id: serializer.fromJson<String>(json['id']),
      projectId: serializer.fromJson<String?>(json['projectId']),
      title: serializer.fromJson<String>(json['title']),
      path: serializer.fromJson<String>(json['path']),
      galleryUri: serializer.fromJson<String?>(json['galleryUri']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      sizeBytes: serializer.fromJson<int>(json['sizeBytes']),
      width: serializer.fromJson<int>(json['width']),
      height: serializer.fromJson<int>(json['height']),
      thumbnailPath: serializer.fromJson<String?>(json['thumbnailPath']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'projectId': serializer.toJson<String?>(projectId),
      'title': serializer.toJson<String>(title),
      'path': serializer.toJson<String>(path),
      'galleryUri': serializer.toJson<String?>(galleryUri),
      'durationMs': serializer.toJson<int>(durationMs),
      'sizeBytes': serializer.toJson<int>(sizeBytes),
      'width': serializer.toJson<int>(width),
      'height': serializer.toJson<int>(height),
      'thumbnailPath': serializer.toJson<String?>(thumbnailPath),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  ExportRow copyWith({
    String? id,
    Value<String?> projectId = const Value.absent(),
    String? title,
    String? path,
    Value<String?> galleryUri = const Value.absent(),
    int? durationMs,
    int? sizeBytes,
    int? width,
    int? height,
    Value<String?> thumbnailPath = const Value.absent(),
    DateTime? createdAt,
  }) => ExportRow(
    id: id ?? this.id,
    projectId: projectId.present ? projectId.value : this.projectId,
    title: title ?? this.title,
    path: path ?? this.path,
    galleryUri: galleryUri.present ? galleryUri.value : this.galleryUri,
    durationMs: durationMs ?? this.durationMs,
    sizeBytes: sizeBytes ?? this.sizeBytes,
    width: width ?? this.width,
    height: height ?? this.height,
    thumbnailPath: thumbnailPath.present ? thumbnailPath.value : this.thumbnailPath,
    createdAt: createdAt ?? this.createdAt,
  );
  ExportRow copyWithCompanion(ExportsCompanion data) {
    return ExportRow(
      id: data.id.present ? data.id.value : this.id,
      projectId: data.projectId.present ? data.projectId.value : this.projectId,
      title: data.title.present ? data.title.value : this.title,
      path: data.path.present ? data.path.value : this.path,
      galleryUri: data.galleryUri.present ? data.galleryUri.value : this.galleryUri,
      durationMs: data.durationMs.present ? data.durationMs.value : this.durationMs,
      sizeBytes: data.sizeBytes.present ? data.sizeBytes.value : this.sizeBytes,
      width: data.width.present ? data.width.value : this.width,
      height: data.height.present ? data.height.value : this.height,
      thumbnailPath: data.thumbnailPath.present ? data.thumbnailPath.value : this.thumbnailPath,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ExportRow(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('path: $path, ')
          ..write('galleryUri: $galleryUri, ')
          ..write('durationMs: $durationMs, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('thumbnailPath: $thumbnailPath, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    projectId,
    title,
    path,
    galleryUri,
    durationMs,
    sizeBytes,
    width,
    height,
    thumbnailPath,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ExportRow &&
          other.id == this.id &&
          other.projectId == this.projectId &&
          other.title == this.title &&
          other.path == this.path &&
          other.galleryUri == this.galleryUri &&
          other.durationMs == this.durationMs &&
          other.sizeBytes == this.sizeBytes &&
          other.width == this.width &&
          other.height == this.height &&
          other.thumbnailPath == this.thumbnailPath &&
          other.createdAt == this.createdAt);
}

class ExportsCompanion extends UpdateCompanion<ExportRow> {
  final Value<String> id;
  final Value<String?> projectId;
  final Value<String> title;
  final Value<String> path;
  final Value<String?> galleryUri;
  final Value<int> durationMs;
  final Value<int> sizeBytes;
  final Value<int> width;
  final Value<int> height;
  final Value<String?> thumbnailPath;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const ExportsCompanion({
    this.id = const Value.absent(),
    this.projectId = const Value.absent(),
    this.title = const Value.absent(),
    this.path = const Value.absent(),
    this.galleryUri = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.width = const Value.absent(),
    this.height = const Value.absent(),
    this.thumbnailPath = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ExportsCompanion.insert({
    required String id,
    this.projectId = const Value.absent(),
    required String title,
    required String path,
    this.galleryUri = const Value.absent(),
    required int durationMs,
    required int sizeBytes,
    required int width,
    required int height,
    this.thumbnailPath = const Value.absent(),
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       path = Value(path),
       durationMs = Value(durationMs),
       sizeBytes = Value(sizeBytes),
       width = Value(width),
       height = Value(height),
       createdAt = Value(createdAt);
  static Insertable<ExportRow> custom({
    Expression<String>? id,
    Expression<String>? projectId,
    Expression<String>? title,
    Expression<String>? path,
    Expression<String>? galleryUri,
    Expression<int>? durationMs,
    Expression<int>? sizeBytes,
    Expression<int>? width,
    Expression<int>? height,
    Expression<String>? thumbnailPath,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (projectId != null) 'project_id': projectId,
      if (title != null) 'title': title,
      if (path != null) 'path': path,
      if (galleryUri != null) 'gallery_uri': galleryUri,
      if (durationMs != null) 'duration_ms': durationMs,
      if (sizeBytes != null) 'size_bytes': sizeBytes,
      if (width != null) 'width': width,
      if (height != null) 'height': height,
      if (thumbnailPath != null) 'thumbnail_path': thumbnailPath,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ExportsCompanion copyWith({
    Value<String>? id,
    Value<String?>? projectId,
    Value<String>? title,
    Value<String>? path,
    Value<String?>? galleryUri,
    Value<int>? durationMs,
    Value<int>? sizeBytes,
    Value<int>? width,
    Value<int>? height,
    Value<String?>? thumbnailPath,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return ExportsCompanion(
      id: id ?? this.id,
      projectId: projectId ?? this.projectId,
      title: title ?? this.title,
      path: path ?? this.path,
      galleryUri: galleryUri ?? this.galleryUri,
      durationMs: durationMs ?? this.durationMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      width: width ?? this.width,
      height: height ?? this.height,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (projectId.present) {
      map['project_id'] = Variable<String>(projectId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (path.present) {
      map['path'] = Variable<String>(path.value);
    }
    if (galleryUri.present) {
      map['gallery_uri'] = Variable<String>(galleryUri.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (sizeBytes.present) {
      map['size_bytes'] = Variable<int>(sizeBytes.value);
    }
    if (width.present) {
      map['width'] = Variable<int>(width.value);
    }
    if (height.present) {
      map['height'] = Variable<int>(height.value);
    }
    if (thumbnailPath.present) {
      map['thumbnail_path'] = Variable<String>(thumbnailPath.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExportsCompanion(')
          ..write('id: $id, ')
          ..write('projectId: $projectId, ')
          ..write('title: $title, ')
          ..write('path: $path, ')
          ..write('galleryUri: $galleryUri, ')
          ..write('durationMs: $durationMs, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('width: $width, ')
          ..write('height: $height, ')
          ..write('thumbnailPath: $thumbnailPath, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SavedStylesTable extends SavedStyles with TableInfo<$SavedStylesTable, SavedStyleRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SavedStylesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    additionalChecks: GeneratedColumn.checkTextLength(minTextLength: 1, maxTextLength: 40),
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _profileJsonMeta = const VerificationMeta('profileJson');
  @override
  late final GeneratedColumn<String> profileJson = GeneratedColumn<String>(
    'profile_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta('createdAt');
  @override
  late final GeneratedColumn<DateTime> createdAt = GeneratedColumn<DateTime>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, name, profileJson, createdAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'saved_styles';
  @override
  VerificationContext validateIntegrity(Insertable<SavedStyleRow> instance, {bool isInserting = false}) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(_nameMeta, name.isAcceptableOrUnknown(data['name']!, _nameMeta));
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('profile_json')) {
      context.handle(_profileJsonMeta, profileJson.isAcceptableOrUnknown(data['profile_json']!, _profileJsonMeta));
    } else if (isInserting) {
      context.missing(_profileJsonMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(_createdAtMeta, createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta));
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  SavedStyleRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SavedStyleRow(
      id: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}id'])!,
      name: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}name'])!,
      profileJson: attachedDatabase.typeMapping.read(DriftSqlType.string, data['${effectivePrefix}profile_json'])!,
      createdAt: attachedDatabase.typeMapping.read(DriftSqlType.dateTime, data['${effectivePrefix}created_at'])!,
    );
  }

  @override
  $SavedStylesTable createAlias(String alias) {
    return $SavedStylesTable(attachedDatabase, alias);
  }
}

class SavedStyleRow extends DataClass implements Insertable<SavedStyleRow> {
  final String id;
  final String name;
  final String profileJson;
  final DateTime createdAt;
  const SavedStyleRow({required this.id, required this.name, required this.profileJson, required this.createdAt});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['profile_json'] = Variable<String>(profileJson);
    map['created_at'] = Variable<DateTime>(createdAt);
    return map;
  }

  SavedStylesCompanion toCompanion(bool nullToAbsent) {
    return SavedStylesCompanion(
      id: Value(id),
      name: Value(name),
      profileJson: Value(profileJson),
      createdAt: Value(createdAt),
    );
  }

  factory SavedStyleRow.fromJson(Map<String, dynamic> json, {ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SavedStyleRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      profileJson: serializer.fromJson<String>(json['profileJson']),
      createdAt: serializer.fromJson<DateTime>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'profileJson': serializer.toJson<String>(profileJson),
      'createdAt': serializer.toJson<DateTime>(createdAt),
    };
  }

  SavedStyleRow copyWith({String? id, String? name, String? profileJson, DateTime? createdAt}) => SavedStyleRow(
    id: id ?? this.id,
    name: name ?? this.name,
    profileJson: profileJson ?? this.profileJson,
    createdAt: createdAt ?? this.createdAt,
  );
  SavedStyleRow copyWithCompanion(SavedStylesCompanion data) {
    return SavedStyleRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      profileJson: data.profileJson.present ? data.profileJson.value : this.profileJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SavedStyleRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('profileJson: $profileJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, name, profileJson, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SavedStyleRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.profileJson == this.profileJson &&
          other.createdAt == this.createdAt);
}

class SavedStylesCompanion extends UpdateCompanion<SavedStyleRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> profileJson;
  final Value<DateTime> createdAt;
  final Value<int> rowid;
  const SavedStylesCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.profileJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SavedStylesCompanion.insert({
    required String id,
    required String name,
    required String profileJson,
    required DateTime createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       profileJson = Value(profileJson),
       createdAt = Value(createdAt);
  static Insertable<SavedStyleRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? profileJson,
    Expression<DateTime>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (profileJson != null) 'profile_json': profileJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SavedStylesCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? profileJson,
    Value<DateTime>? createdAt,
    Value<int>? rowid,
  }) {
    return SavedStylesCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      profileJson: profileJson ?? this.profileJson,
      createdAt: createdAt ?? this.createdAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (profileJson.present) {
      map['profile_json'] = Variable<String>(profileJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<DateTime>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SavedStylesCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('profileJson: $profileJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $ProjectsTable projects = $ProjectsTable(this);
  late final $ClipsTable clips = $ClipsTable(this);
  late final $AnalysisResultsTable analysisResults = $AnalysisResultsTable(this);
  late final $SuggestionsTable suggestions = $SuggestionsTable(this);
  late final $EditDocsTable editDocs = $EditDocsTable(this);
  late final $ExportsTable exports = $ExportsTable(this);
  late final $SavedStylesTable savedStyles = $SavedStylesTable(this);
  @override
  Iterable<TableInfo<Table, Object?>> get allTables => allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    projects,
    clips,
    analysisResults,
    suggestions,
    editDocs,
    exports,
    savedStyles,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName('projects', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('clips', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('projects', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('analysis_results', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('clips', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('analysis_results', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('projects', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('suggestions', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('clips', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('suggestions', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName('projects', limitUpdateKind: UpdateKind.delete),
      result: [TableUpdate('exports', kind: UpdateKind.update)],
    ),
  ]);
}

typedef $$ProjectsTableCreateCompanionBuilder =
    ProjectsCompanion Function({
      required String id,
      required String title,
      Value<String> language,
      Value<String> outputPreset,
      required DateTime createdAt,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$ProjectsTableUpdateCompanionBuilder =
    ProjectsCompanion Function({
      Value<String> id,
      Value<String> title,
      Value<String> language,
      Value<String> outputPreset,
      Value<DateTime> createdAt,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

final class $$ProjectsTableReferences extends BaseReferences<_$AppDatabase, $ProjectsTable, ProjectRow> {
  $$ProjectsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$ClipsTable, List<ClipRow>> _clipsRefsTable(_$AppDatabase db) =>
      MultiTypedResultKey.fromTable(db.clips, aliasName: 'projects__id__clips__project_id');

  $$ClipsTableProcessedTableManager get clipsRefs {
    final manager = $$ClipsTableTableManager(
      $_db,
      $_db.clips,
    ).filter((f) => f.projectId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_clipsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$AnalysisResultsTable, List<AnalysisResultRow>> _analysisResultsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(db.analysisResults, aliasName: 'projects__id__analysis_results__project_id');

  $$AnalysisResultsTableProcessedTableManager get analysisResultsRefs {
    final manager = $$AnalysisResultsTableTableManager(
      $_db,
      $_db.analysisResults,
    ).filter((f) => f.projectId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_analysisResultsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$SuggestionsTable, List<SuggestionRow>> _suggestionsRefsTable(_$AppDatabase db) =>
      MultiTypedResultKey.fromTable(db.suggestions, aliasName: 'projects__id__suggestions__project_id');

  $$SuggestionsTableProcessedTableManager get suggestionsRefs {
    final manager = $$SuggestionsTableTableManager(
      $_db,
      $_db.suggestions,
    ).filter((f) => f.projectId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_suggestionsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$ExportsTable, List<ExportRow>> _exportsRefsTable(_$AppDatabase db) =>
      MultiTypedResultKey.fromTable(db.exports, aliasName: 'projects__id__exports__project_id');

  $$ExportsTableProcessedTableManager get exportsRefs {
    final manager = $$ExportsTableTableManager(
      $_db,
      $_db.exports,
    ).filter((f) => f.projectId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_exportsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$ProjectsTableFilterComposer extends Composer<_$AppDatabase, $ProjectsTable> {
  $$ProjectsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get language =>
      $composableBuilder(column: $table.language, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get outputPreset =>
      $composableBuilder(column: $table.outputPreset, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));

  Expression<bool> clipsRefs(Expression<bool> Function($$ClipsTableFilterComposer f) f) {
    final $$ClipsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableFilterComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<bool> analysisResultsRefs(Expression<bool> Function($$AnalysisResultsTableFilterComposer f) f) {
    final $$AnalysisResultsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.analysisResults,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$AnalysisResultsTableFilterComposer(
                $db: $db,
                $table: $db.analysisResults,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<bool> suggestionsRefs(Expression<bool> Function($$SuggestionsTableFilterComposer f) f) {
    final $$SuggestionsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.suggestions,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$SuggestionsTableFilterComposer(
                $db: $db,
                $table: $db.suggestions,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<bool> exportsRefs(Expression<bool> Function($$ExportsTableFilterComposer f) f) {
    final $$ExportsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.exports,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ExportsTableFilterComposer(
                $db: $db,
                $table: $db.exports,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }
}

class $$ProjectsTableOrderingComposer extends Composer<_$AppDatabase, $ProjectsTable> {
  $$ProjectsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get language =>
      $composableBuilder(column: $table.language, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get outputPreset =>
      $composableBuilder(column: $table.outputPreset, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$ProjectsTableAnnotationComposer extends Composer<_$AppDatabase, $ProjectsTable> {
  $$ProjectsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get language => $composableBuilder(column: $table.language, builder: (column) => column);

  GeneratedColumn<String> get outputPreset =>
      $composableBuilder(column: $table.outputPreset, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);

  Expression<T> clipsRefs<T extends Object>(Expression<T> Function($$ClipsTableAnnotationComposer a) f) {
    final $$ClipsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableAnnotationComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<T> analysisResultsRefs<T extends Object>(
    Expression<T> Function($$AnalysisResultsTableAnnotationComposer a) f,
  ) {
    final $$AnalysisResultsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.analysisResults,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$AnalysisResultsTableAnnotationComposer(
                $db: $db,
                $table: $db.analysisResults,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<T> suggestionsRefs<T extends Object>(Expression<T> Function($$SuggestionsTableAnnotationComposer a) f) {
    final $$SuggestionsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.suggestions,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$SuggestionsTableAnnotationComposer(
                $db: $db,
                $table: $db.suggestions,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<T> exportsRefs<T extends Object>(Expression<T> Function($$ExportsTableAnnotationComposer a) f) {
    final $$ExportsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.exports,
      getReferencedColumn: (t) => t.projectId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ExportsTableAnnotationComposer(
                $db: $db,
                $table: $db.exports,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }
}

class $$ProjectsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ProjectsTable,
          ProjectRow,
          $$ProjectsTableFilterComposer,
          $$ProjectsTableOrderingComposer,
          $$ProjectsTableAnnotationComposer,
          $$ProjectsTableCreateCompanionBuilder,
          $$ProjectsTableUpdateCompanionBuilder,
          (ProjectRow, $$ProjectsTableReferences),
          ProjectRow,
          PrefetchHooks Function({bool clipsRefs, bool analysisResultsRefs, bool suggestionsRefs, bool exportsRefs})
        > {
  $$ProjectsTableTableManager(_$AppDatabase db, $ProjectsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ProjectsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ProjectsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ProjectsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> language = const Value.absent(),
                Value<String> outputPreset = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ProjectsCompanion(
                id: id,
                title: title,
                language: language,
                outputPreset: outputPreset,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                Value<String> language = const Value.absent(),
                Value<String> outputPreset = const Value.absent(),
                required DateTime createdAt,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => ProjectsCompanion.insert(
                id: id,
                title: title,
                language: language,
                outputPreset: outputPreset,
                createdAt: createdAt,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable<$ProjectsTable, ProjectRow>(table),
                          $$ProjectsTableReferences(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: ({
            clipsRefs = false,
            analysisResultsRefs = false,
            suggestionsRefs = false,
            exportsRefs = false,
          }) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (clipsRefs) db.clips,
                if (analysisResultsRefs) db.analysisResults,
                if (suggestionsRefs) db.suggestions,
                if (exportsRefs) db.exports,
              ],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (clipsRefs)
                    await $_getPrefetchedDataByColumns<ProjectRow, $ProjectsTable, ClipRow, $ClipsTable>(
                      currentTable: table,
                      referencedTable: $$ProjectsTableReferences._clipsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ProjectsTableReferences(db, table, p0).clipsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'project_id',
                      typedResults: items,
                    ),
                  if (analysisResultsRefs)
                    await $_getPrefetchedDataByColumns<
                      ProjectRow,
                      $ProjectsTable,
                      AnalysisResultRow,
                      $AnalysisResultsTable
                    >(
                      currentTable: table,
                      referencedTable: $$ProjectsTableReferences._analysisResultsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ProjectsTableReferences(db, table, p0).analysisResultsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'project_id',
                      typedResults: items,
                    ),
                  if (suggestionsRefs)
                    await $_getPrefetchedDataByColumns<ProjectRow, $ProjectsTable, SuggestionRow, $SuggestionsTable>(
                      currentTable: table,
                      referencedTable: $$ProjectsTableReferences._suggestionsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ProjectsTableReferences(db, table, p0).suggestionsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'project_id',
                      typedResults: items,
                    ),
                  if (exportsRefs)
                    await $_getPrefetchedDataByColumns<ProjectRow, $ProjectsTable, ExportRow, $ExportsTable>(
                      currentTable: table,
                      referencedTable: $$ProjectsTableReferences._exportsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ProjectsTableReferences(db, table, p0).exportsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'project_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ProjectsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ProjectsTable,
      ProjectRow,
      $$ProjectsTableFilterComposer,
      $$ProjectsTableOrderingComposer,
      $$ProjectsTableAnnotationComposer,
      $$ProjectsTableCreateCompanionBuilder,
      $$ProjectsTableUpdateCompanionBuilder,
      (ProjectRow, $$ProjectsTableReferences),
      ProjectRow,
      PrefetchHooks Function({bool clipsRefs, bool analysisResultsRefs, bool suggestionsRefs, bool exportsRefs})
    >;
typedef $$ClipsTableCreateCompanionBuilder =
    ClipsCompanion Function({
      required String id,
      required String projectId,
      required int position,
      required String uri,
      Value<String?> displayName,
      required int durationMs,
      required int width,
      required int height,
      Value<int> rotation,
      Value<double> fps,
      Value<bool> hasAudio,
      Value<bool> isHdr,
      Value<int?> recordedAtMs,
      Value<int?> sizeBytes,
      Value<String?> thumbnailPath,
      Value<bool> accessPersisted,
      Value<bool> isImage,
      Value<int> rowid,
    });
typedef $$ClipsTableUpdateCompanionBuilder =
    ClipsCompanion Function({
      Value<String> id,
      Value<String> projectId,
      Value<int> position,
      Value<String> uri,
      Value<String?> displayName,
      Value<int> durationMs,
      Value<int> width,
      Value<int> height,
      Value<int> rotation,
      Value<double> fps,
      Value<bool> hasAudio,
      Value<bool> isHdr,
      Value<int?> recordedAtMs,
      Value<int?> sizeBytes,
      Value<String?> thumbnailPath,
      Value<bool> accessPersisted,
      Value<bool> isImage,
      Value<int> rowid,
    });

final class $$ClipsTableReferences extends BaseReferences<_$AppDatabase, $ClipsTable, ClipRow> {
  $$ClipsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ProjectsTable _projectIdTable(_$AppDatabase db) => db.projects.createAlias('clips__project_id__projects__id');

  $$ProjectsTableProcessedTableManager get projectId {
    final $_column = $_itemColumn<String>('project_id')!;

    final manager = $$ProjectsTableTableManager($_db, $_db.projects).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_projectIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static MultiTypedResultKey<$AnalysisResultsTable, List<AnalysisResultRow>> _analysisResultsRefsTable(
    _$AppDatabase db,
  ) => MultiTypedResultKey.fromTable(db.analysisResults, aliasName: 'clips__id__analysis_results__clip_id');

  $$AnalysisResultsTableProcessedTableManager get analysisResultsRefs {
    final manager = $$AnalysisResultsTableTableManager(
      $_db,
      $_db.analysisResults,
    ).filter((f) => f.clipId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_analysisResultsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }

  static MultiTypedResultKey<$SuggestionsTable, List<SuggestionRow>> _suggestionsRefsTable(_$AppDatabase db) =>
      MultiTypedResultKey.fromTable(db.suggestions, aliasName: 'clips__id__suggestions__clip_id');

  $$SuggestionsTableProcessedTableManager get suggestionsRefs {
    final manager = $$SuggestionsTableTableManager(
      $_db,
      $_db.suggestions,
    ).filter((f) => f.clipId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_suggestionsRefsTable($_db));
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: cache));
  }
}

class $$ClipsTableFilterComposer extends Composer<_$AppDatabase, $ClipsTable> {
  $$ClipsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get uri => $composableBuilder(column: $table.uri, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get displayName =>
      $composableBuilder(column: $table.displayName, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get durationMs =>
      $composableBuilder(column: $table.durationMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get width => $composableBuilder(column: $table.width, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get rotation =>
      $composableBuilder(column: $table.rotation, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get fps => $composableBuilder(column: $table.fps, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get hasAudio =>
      $composableBuilder(column: $table.hasAudio, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isHdr => $composableBuilder(column: $table.isHdr, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get recordedAtMs =>
      $composableBuilder(column: $table.recordedAtMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get thumbnailPath =>
      $composableBuilder(column: $table.thumbnailPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get accessPersisted =>
      $composableBuilder(column: $table.accessPersisted, builder: (column) => ColumnFilters(column));

  ColumnFilters<bool> get isImage =>
      $composableBuilder(column: $table.isImage, builder: (column) => ColumnFilters(column));

  $$ProjectsTableFilterComposer get projectId {
    final $$ProjectsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableFilterComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  Expression<bool> analysisResultsRefs(Expression<bool> Function($$AnalysisResultsTableFilterComposer f) f) {
    final $$AnalysisResultsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.analysisResults,
      getReferencedColumn: (t) => t.clipId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$AnalysisResultsTableFilterComposer(
                $db: $db,
                $table: $db.analysisResults,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<bool> suggestionsRefs(Expression<bool> Function($$SuggestionsTableFilterComposer f) f) {
    final $$SuggestionsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.suggestions,
      getReferencedColumn: (t) => t.clipId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$SuggestionsTableFilterComposer(
                $db: $db,
                $table: $db.suggestions,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }
}

class $$ClipsTableOrderingComposer extends Composer<_$AppDatabase, $ClipsTable> {
  $$ClipsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get uri =>
      $composableBuilder(column: $table.uri, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get displayName =>
      $composableBuilder(column: $table.displayName, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get durationMs =>
      $composableBuilder(column: $table.durationMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get width =>
      $composableBuilder(column: $table.width, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get rotation =>
      $composableBuilder(column: $table.rotation, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get fps =>
      $composableBuilder(column: $table.fps, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get hasAudio =>
      $composableBuilder(column: $table.hasAudio, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isHdr =>
      $composableBuilder(column: $table.isHdr, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get recordedAtMs =>
      $composableBuilder(column: $table.recordedAtMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get thumbnailPath =>
      $composableBuilder(column: $table.thumbnailPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get accessPersisted =>
      $composableBuilder(column: $table.accessPersisted, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<bool> get isImage =>
      $composableBuilder(column: $table.isImage, builder: (column) => ColumnOrderings(column));

  $$ProjectsTableOrderingComposer get projectId {
    final $$ProjectsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableOrderingComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$ClipsTableAnnotationComposer extends Composer<_$AppDatabase, $ClipsTable> {
  $$ClipsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get position => $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get uri => $composableBuilder(column: $table.uri, builder: (column) => column);

  GeneratedColumn<String> get displayName =>
      $composableBuilder(column: $table.displayName, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(column: $table.durationMs, builder: (column) => column);

  GeneratedColumn<int> get width => $composableBuilder(column: $table.width, builder: (column) => column);

  GeneratedColumn<int> get height => $composableBuilder(column: $table.height, builder: (column) => column);

  GeneratedColumn<int> get rotation => $composableBuilder(column: $table.rotation, builder: (column) => column);

  GeneratedColumn<double> get fps => $composableBuilder(column: $table.fps, builder: (column) => column);

  GeneratedColumn<bool> get hasAudio => $composableBuilder(column: $table.hasAudio, builder: (column) => column);

  GeneratedColumn<bool> get isHdr => $composableBuilder(column: $table.isHdr, builder: (column) => column);

  GeneratedColumn<int> get recordedAtMs => $composableBuilder(column: $table.recordedAtMs, builder: (column) => column);

  GeneratedColumn<int> get sizeBytes => $composableBuilder(column: $table.sizeBytes, builder: (column) => column);

  GeneratedColumn<String> get thumbnailPath =>
      $composableBuilder(column: $table.thumbnailPath, builder: (column) => column);

  GeneratedColumn<bool> get accessPersisted =>
      $composableBuilder(column: $table.accessPersisted, builder: (column) => column);

  GeneratedColumn<bool> get isImage => $composableBuilder(column: $table.isImage, builder: (column) => column);

  $$ProjectsTableAnnotationComposer get projectId {
    final $$ProjectsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableAnnotationComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  Expression<T> analysisResultsRefs<T extends Object>(
    Expression<T> Function($$AnalysisResultsTableAnnotationComposer a) f,
  ) {
    final $$AnalysisResultsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.analysisResults,
      getReferencedColumn: (t) => t.clipId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$AnalysisResultsTableAnnotationComposer(
                $db: $db,
                $table: $db.analysisResults,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }

  Expression<T> suggestionsRefs<T extends Object>(Expression<T> Function($$SuggestionsTableAnnotationComposer a) f) {
    final $$SuggestionsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.suggestions,
      getReferencedColumn: (t) => t.clipId,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$SuggestionsTableAnnotationComposer(
                $db: $db,
                $table: $db.suggestions,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return f(composer);
  }
}

class $$ClipsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ClipsTable,
          ClipRow,
          $$ClipsTableFilterComposer,
          $$ClipsTableOrderingComposer,
          $$ClipsTableAnnotationComposer,
          $$ClipsTableCreateCompanionBuilder,
          $$ClipsTableUpdateCompanionBuilder,
          (ClipRow, $$ClipsTableReferences),
          ClipRow,
          PrefetchHooks Function({bool projectId, bool analysisResultsRefs, bool suggestionsRefs})
        > {
  $$ClipsTableTableManager(_$AppDatabase db, $ClipsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ClipsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ClipsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ClipsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> uri = const Value.absent(),
                Value<String?> displayName = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<int> width = const Value.absent(),
                Value<int> height = const Value.absent(),
                Value<int> rotation = const Value.absent(),
                Value<double> fps = const Value.absent(),
                Value<bool> hasAudio = const Value.absent(),
                Value<bool> isHdr = const Value.absent(),
                Value<int?> recordedAtMs = const Value.absent(),
                Value<int?> sizeBytes = const Value.absent(),
                Value<String?> thumbnailPath = const Value.absent(),
                Value<bool> accessPersisted = const Value.absent(),
                Value<bool> isImage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ClipsCompanion(
                id: id,
                projectId: projectId,
                position: position,
                uri: uri,
                displayName: displayName,
                durationMs: durationMs,
                width: width,
                height: height,
                rotation: rotation,
                fps: fps,
                hasAudio: hasAudio,
                isHdr: isHdr,
                recordedAtMs: recordedAtMs,
                sizeBytes: sizeBytes,
                thumbnailPath: thumbnailPath,
                accessPersisted: accessPersisted,
                isImage: isImage,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                required int position,
                required String uri,
                Value<String?> displayName = const Value.absent(),
                required int durationMs,
                required int width,
                required int height,
                Value<int> rotation = const Value.absent(),
                Value<double> fps = const Value.absent(),
                Value<bool> hasAudio = const Value.absent(),
                Value<bool> isHdr = const Value.absent(),
                Value<int?> recordedAtMs = const Value.absent(),
                Value<int?> sizeBytes = const Value.absent(),
                Value<String?> thumbnailPath = const Value.absent(),
                Value<bool> accessPersisted = const Value.absent(),
                Value<bool> isImage = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ClipsCompanion.insert(
                id: id,
                projectId: projectId,
                position: position,
                uri: uri,
                displayName: displayName,
                durationMs: durationMs,
                width: width,
                height: height,
                rotation: rotation,
                fps: fps,
                hasAudio: hasAudio,
                isHdr: isHdr,
                recordedAtMs: recordedAtMs,
                sizeBytes: sizeBytes,
                thumbnailPath: thumbnailPath,
                accessPersisted: accessPersisted,
                isImage: isImage,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map((e) => (e.readTable<$ClipsTable, ClipRow>(table), $$ClipsTableReferences(db, table, e)))
                      .toList(),
          prefetchHooksCallback: ({projectId = false, analysisResultsRefs = false, suggestionsRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [
                if (analysisResultsRefs) db.analysisResults,
                if (suggestionsRefs) db.suggestions,
              ],
              addJoins: <
                T extends TableManagerState<
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic
                >
              >(state) {
                if (projectId) {
                  state =
                      state.withJoin(
                            currentTable: table,
                            currentColumn: table.projectId,
                            referencedTable: $$ClipsTableReferences._projectIdTable(db),
                            referencedColumn: $$ClipsTableReferences._projectIdTable(db).id,
                          )
                          as T;
                }

                return state;
              },
              getPrefetchedDataCallback: (items) async {
                return [
                  if (analysisResultsRefs)
                    await $_getPrefetchedDataByColumns<ClipRow, $ClipsTable, AnalysisResultRow, $AnalysisResultsTable>(
                      currentTable: table,
                      referencedTable: $$ClipsTableReferences._analysisResultsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ClipsTableReferences(db, table, p0).analysisResultsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'clip_id',
                      typedResults: items,
                    ),
                  if (suggestionsRefs)
                    await $_getPrefetchedDataByColumns<ClipRow, $ClipsTable, SuggestionRow, $SuggestionsTable>(
                      currentTable: table,
                      referencedTable: $$ClipsTableReferences._suggestionsRefsTable(db),
                      managerFromTypedResult: (p0) => $$ClipsTableReferences(db, table, p0).suggestionsRefs,
                      currentColumn: 'id',
                      referencedColumn: 'clip_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ClipsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ClipsTable,
      ClipRow,
      $$ClipsTableFilterComposer,
      $$ClipsTableOrderingComposer,
      $$ClipsTableAnnotationComposer,
      $$ClipsTableCreateCompanionBuilder,
      $$ClipsTableUpdateCompanionBuilder,
      (ClipRow, $$ClipsTableReferences),
      ClipRow,
      PrefetchHooks Function({bool projectId, bool analysisResultsRefs, bool suggestionsRefs})
    >;
typedef $$AnalysisResultsTableCreateCompanionBuilder =
    AnalysisResultsCompanion Function({
      required String id,
      required String projectId,
      Value<String?> clipId,
      required String kind,
      required String json,
      Value<String?> provenance,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$AnalysisResultsTableUpdateCompanionBuilder =
    AnalysisResultsCompanion Function({
      Value<String> id,
      Value<String> projectId,
      Value<String?> clipId,
      Value<String> kind,
      Value<String> json,
      Value<String?> provenance,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$AnalysisResultsTableReferences
    extends BaseReferences<_$AppDatabase, $AnalysisResultsTable, AnalysisResultRow> {
  $$AnalysisResultsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ProjectsTable _projectIdTable(_$AppDatabase db) =>
      db.projects.createAlias('analysis_results__project_id__projects__id');

  $$ProjectsTableProcessedTableManager get projectId {
    final $_column = $_itemColumn<String>('project_id')!;

    final manager = $$ProjectsTableTableManager($_db, $_db.projects).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_projectIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $ClipsTable _clipIdTable(_$AppDatabase db) => db.clips.createAlias('analysis_results__clip_id__clips__id');

  $$ClipsTableProcessedTableManager? get clipId {
    final $_column = $_itemColumn<String>('clip_id');
    if ($_column == null) return null;
    final manager = $$ClipsTableTableManager($_db, $_db.clips).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_clipIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$AnalysisResultsTableFilterComposer extends Composer<_$AppDatabase, $AnalysisResultsTable> {
  $$AnalysisResultsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get json => $composableBuilder(column: $table.json, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get provenance =>
      $composableBuilder(column: $table.provenance, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$ProjectsTableFilterComposer get projectId {
    final $$ProjectsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableFilterComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  $$ClipsTableFilterComposer get clipId {
    final $$ClipsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.clipId,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableFilterComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$AnalysisResultsTableOrderingComposer extends Composer<_$AppDatabase, $AnalysisResultsTable> {
  $$AnalysisResultsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get provenance =>
      $composableBuilder(column: $table.provenance, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$ProjectsTableOrderingComposer get projectId {
    final $$ProjectsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableOrderingComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  $$ClipsTableOrderingComposer get clipId {
    final $$ClipsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.clipId,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableOrderingComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$AnalysisResultsTableAnnotationComposer extends Composer<_$AppDatabase, $AnalysisResultsTable> {
  $$AnalysisResultsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get json => $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<String> get provenance => $composableBuilder(column: $table.provenance, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$ProjectsTableAnnotationComposer get projectId {
    final $$ProjectsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableAnnotationComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  $$ClipsTableAnnotationComposer get clipId {
    final $$ClipsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.clipId,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableAnnotationComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$AnalysisResultsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $AnalysisResultsTable,
          AnalysisResultRow,
          $$AnalysisResultsTableFilterComposer,
          $$AnalysisResultsTableOrderingComposer,
          $$AnalysisResultsTableAnnotationComposer,
          $$AnalysisResultsTableCreateCompanionBuilder,
          $$AnalysisResultsTableUpdateCompanionBuilder,
          (AnalysisResultRow, $$AnalysisResultsTableReferences),
          AnalysisResultRow,
          PrefetchHooks Function({bool projectId, bool clipId})
        > {
  $$AnalysisResultsTableTableManager(_$AppDatabase db, $AnalysisResultsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$AnalysisResultsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$AnalysisResultsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$AnalysisResultsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String?> clipId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<String?> provenance = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => AnalysisResultsCompanion(
                id: id,
                projectId: projectId,
                clipId: clipId,
                kind: kind,
                json: json,
                provenance: provenance,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                Value<String?> clipId = const Value.absent(),
                required String kind,
                required String json,
                Value<String?> provenance = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => AnalysisResultsCompanion.insert(
                id: id,
                projectId: projectId,
                clipId: clipId,
                kind: kind,
                json: json,
                provenance: provenance,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable<$AnalysisResultsTable, AnalysisResultRow>(table),
                          $$AnalysisResultsTableReferences(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: ({projectId = false, clipId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins: <
                T extends TableManagerState<
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic
                >
              >(state) {
                if (projectId) {
                  state =
                      state.withJoin(
                            currentTable: table,
                            currentColumn: table.projectId,
                            referencedTable: $$AnalysisResultsTableReferences._projectIdTable(db),
                            referencedColumn: $$AnalysisResultsTableReferences._projectIdTable(db).id,
                          )
                          as T;
                }
                if (clipId) {
                  state =
                      state.withJoin(
                            currentTable: table,
                            currentColumn: table.clipId,
                            referencedTable: $$AnalysisResultsTableReferences._clipIdTable(db),
                            referencedColumn: $$AnalysisResultsTableReferences._clipIdTable(db).id,
                          )
                          as T;
                }

                return state;
              },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$AnalysisResultsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $AnalysisResultsTable,
      AnalysisResultRow,
      $$AnalysisResultsTableFilterComposer,
      $$AnalysisResultsTableOrderingComposer,
      $$AnalysisResultsTableAnnotationComposer,
      $$AnalysisResultsTableCreateCompanionBuilder,
      $$AnalysisResultsTableUpdateCompanionBuilder,
      (AnalysisResultRow, $$AnalysisResultsTableReferences),
      AnalysisResultRow,
      PrefetchHooks Function({bool projectId, bool clipId})
    >;
typedef $$SuggestionsTableCreateCompanionBuilder =
    SuggestionsCompanion Function({
      required String id,
      required String projectId,
      Value<String?> clipId,
      required String kind,
      required double startSeconds,
      required double endSeconds,
      Value<String> payload,
      Value<double?> confidence,
      Value<String?> reason,
      Value<String> status,
      Value<String?> provenance,
      Value<int> rowid,
    });
typedef $$SuggestionsTableUpdateCompanionBuilder =
    SuggestionsCompanion Function({
      Value<String> id,
      Value<String> projectId,
      Value<String?> clipId,
      Value<String> kind,
      Value<double> startSeconds,
      Value<double> endSeconds,
      Value<String> payload,
      Value<double?> confidence,
      Value<String?> reason,
      Value<String> status,
      Value<String?> provenance,
      Value<int> rowid,
    });

final class $$SuggestionsTableReferences extends BaseReferences<_$AppDatabase, $SuggestionsTable, SuggestionRow> {
  $$SuggestionsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ProjectsTable _projectIdTable(_$AppDatabase db) =>
      db.projects.createAlias('suggestions__project_id__projects__id');

  $$ProjectsTableProcessedTableManager get projectId {
    final $_column = $_itemColumn<String>('project_id')!;

    final manager = $$ProjectsTableTableManager($_db, $_db.projects).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_projectIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }

  static $ClipsTable _clipIdTable(_$AppDatabase db) => db.clips.createAlias('suggestions__clip_id__clips__id');

  $$ClipsTableProcessedTableManager? get clipId {
    final $_column = $_itemColumn<String>('clip_id');
    if ($_column == null) return null;
    final manager = $$ClipsTableTableManager($_db, $_db.clips).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_clipIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$SuggestionsTableFilterComposer extends Composer<_$AppDatabase, $SuggestionsTable> {
  $$SuggestionsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get startSeconds =>
      $composableBuilder(column: $table.startSeconds, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get endSeconds =>
      $composableBuilder(column: $table.endSeconds, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => ColumnFilters(column));

  ColumnFilters<double> get confidence =>
      $composableBuilder(column: $table.confidence, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get reason =>
      $composableBuilder(column: $table.reason, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get provenance =>
      $composableBuilder(column: $table.provenance, builder: (column) => ColumnFilters(column));

  $$ProjectsTableFilterComposer get projectId {
    final $$ProjectsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableFilterComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  $$ClipsTableFilterComposer get clipId {
    final $$ClipsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.clipId,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableFilterComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$SuggestionsTableOrderingComposer extends Composer<_$AppDatabase, $SuggestionsTable> {
  $$SuggestionsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get startSeconds =>
      $composableBuilder(column: $table.startSeconds, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get endSeconds =>
      $composableBuilder(column: $table.endSeconds, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get payload =>
      $composableBuilder(column: $table.payload, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<double> get confidence =>
      $composableBuilder(column: $table.confidence, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get reason =>
      $composableBuilder(column: $table.reason, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get status =>
      $composableBuilder(column: $table.status, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get provenance =>
      $composableBuilder(column: $table.provenance, builder: (column) => ColumnOrderings(column));

  $$ProjectsTableOrderingComposer get projectId {
    final $$ProjectsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableOrderingComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  $$ClipsTableOrderingComposer get clipId {
    final $$ClipsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.clipId,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableOrderingComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$SuggestionsTableAnnotationComposer extends Composer<_$AppDatabase, $SuggestionsTable> {
  $$SuggestionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind => $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<double> get startSeconds =>
      $composableBuilder(column: $table.startSeconds, builder: (column) => column);

  GeneratedColumn<double> get endSeconds => $composableBuilder(column: $table.endSeconds, builder: (column) => column);

  GeneratedColumn<String> get payload => $composableBuilder(column: $table.payload, builder: (column) => column);

  GeneratedColumn<double> get confidence => $composableBuilder(column: $table.confidence, builder: (column) => column);

  GeneratedColumn<String> get reason => $composableBuilder(column: $table.reason, builder: (column) => column);

  GeneratedColumn<String> get status => $composableBuilder(column: $table.status, builder: (column) => column);

  GeneratedColumn<String> get provenance => $composableBuilder(column: $table.provenance, builder: (column) => column);

  $$ProjectsTableAnnotationComposer get projectId {
    final $$ProjectsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableAnnotationComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }

  $$ClipsTableAnnotationComposer get clipId {
    final $$ClipsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.clipId,
      referencedTable: $db.clips,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ClipsTableAnnotationComposer(
                $db: $db,
                $table: $db.clips,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$SuggestionsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SuggestionsTable,
          SuggestionRow,
          $$SuggestionsTableFilterComposer,
          $$SuggestionsTableOrderingComposer,
          $$SuggestionsTableAnnotationComposer,
          $$SuggestionsTableCreateCompanionBuilder,
          $$SuggestionsTableUpdateCompanionBuilder,
          (SuggestionRow, $$SuggestionsTableReferences),
          SuggestionRow,
          PrefetchHooks Function({bool projectId, bool clipId})
        > {
  $$SuggestionsTableTableManager(_$AppDatabase db, $SuggestionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SuggestionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SuggestionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SuggestionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> projectId = const Value.absent(),
                Value<String?> clipId = const Value.absent(),
                Value<String> kind = const Value.absent(),
                Value<double> startSeconds = const Value.absent(),
                Value<double> endSeconds = const Value.absent(),
                Value<String> payload = const Value.absent(),
                Value<double?> confidence = const Value.absent(),
                Value<String?> reason = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String?> provenance = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SuggestionsCompanion(
                id: id,
                projectId: projectId,
                clipId: clipId,
                kind: kind,
                startSeconds: startSeconds,
                endSeconds: endSeconds,
                payload: payload,
                confidence: confidence,
                reason: reason,
                status: status,
                provenance: provenance,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String projectId,
                Value<String?> clipId = const Value.absent(),
                required String kind,
                required double startSeconds,
                required double endSeconds,
                Value<String> payload = const Value.absent(),
                Value<double?> confidence = const Value.absent(),
                Value<String?> reason = const Value.absent(),
                Value<String> status = const Value.absent(),
                Value<String?> provenance = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SuggestionsCompanion.insert(
                id: id,
                projectId: projectId,
                clipId: clipId,
                kind: kind,
                startSeconds: startSeconds,
                endSeconds: endSeconds,
                payload: payload,
                confidence: confidence,
                reason: reason,
                status: status,
                provenance: provenance,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable<$SuggestionsTable, SuggestionRow>(table),
                          $$SuggestionsTableReferences(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: ({projectId = false, clipId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins: <
                T extends TableManagerState<
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic
                >
              >(state) {
                if (projectId) {
                  state =
                      state.withJoin(
                            currentTable: table,
                            currentColumn: table.projectId,
                            referencedTable: $$SuggestionsTableReferences._projectIdTable(db),
                            referencedColumn: $$SuggestionsTableReferences._projectIdTable(db).id,
                          )
                          as T;
                }
                if (clipId) {
                  state =
                      state.withJoin(
                            currentTable: table,
                            currentColumn: table.clipId,
                            referencedTable: $$SuggestionsTableReferences._clipIdTable(db),
                            referencedColumn: $$SuggestionsTableReferences._clipIdTable(db).id,
                          )
                          as T;
                }

                return state;
              },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$SuggestionsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SuggestionsTable,
      SuggestionRow,
      $$SuggestionsTableFilterComposer,
      $$SuggestionsTableOrderingComposer,
      $$SuggestionsTableAnnotationComposer,
      $$SuggestionsTableCreateCompanionBuilder,
      $$SuggestionsTableUpdateCompanionBuilder,
      (SuggestionRow, $$SuggestionsTableReferences),
      SuggestionRow,
      PrefetchHooks Function({bool projectId, bool clipId})
    >;
typedef $$EditDocsTableCreateCompanionBuilder =
    EditDocsCompanion Function({
      required String projectId,
      required String json,
      required DateTime updatedAt,
      Value<int> rowid,
    });
typedef $$EditDocsTableUpdateCompanionBuilder =
    EditDocsCompanion Function({
      Value<String> projectId,
      Value<String> json,
      Value<DateTime> updatedAt,
      Value<int> rowid,
    });

class $$EditDocsTableFilterComposer extends Composer<_$AppDatabase, $EditDocsTable> {
  $$EditDocsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get json => $composableBuilder(column: $table.json, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnFilters(column));
}

class $$EditDocsTableOrderingComposer extends Composer<_$AppDatabase, $EditDocsTable> {
  $$EditDocsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get projectId =>
      $composableBuilder(column: $table.projectId, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => ColumnOrderings(column));
}

class $$EditDocsTableAnnotationComposer extends Composer<_$AppDatabase, $EditDocsTable> {
  $$EditDocsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get projectId => $composableBuilder(column: $table.projectId, builder: (column) => column);

  GeneratedColumn<String> get json => $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<DateTime> get updatedAt => $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$EditDocsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $EditDocsTable,
          EditDocRow,
          $$EditDocsTableFilterComposer,
          $$EditDocsTableOrderingComposer,
          $$EditDocsTableAnnotationComposer,
          $$EditDocsTableCreateCompanionBuilder,
          $$EditDocsTableUpdateCompanionBuilder,
          (EditDocRow, BaseReferences<_$AppDatabase, $EditDocsTable, EditDocRow>),
          EditDocRow,
          PrefetchHooks Function()
        > {
  $$EditDocsTableTableManager(_$AppDatabase db, $EditDocsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$EditDocsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$EditDocsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$EditDocsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> projectId = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<DateTime> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => EditDocsCompanion(projectId: projectId, json: json, updatedAt: updatedAt, rowid: rowid),
          createCompanionCallback:
              ({
                required String projectId,
                required String json,
                required DateTime updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => EditDocsCompanion.insert(projectId: projectId, json: json, updatedAt: updatedAt, rowid: rowid),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable<$EditDocsTable, EditDocRow>(table),
                          BaseReferences<_$AppDatabase, $EditDocsTable, EditDocRow>(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$EditDocsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $EditDocsTable,
      EditDocRow,
      $$EditDocsTableFilterComposer,
      $$EditDocsTableOrderingComposer,
      $$EditDocsTableAnnotationComposer,
      $$EditDocsTableCreateCompanionBuilder,
      $$EditDocsTableUpdateCompanionBuilder,
      (EditDocRow, BaseReferences<_$AppDatabase, $EditDocsTable, EditDocRow>),
      EditDocRow,
      PrefetchHooks Function()
    >;
typedef $$ExportsTableCreateCompanionBuilder =
    ExportsCompanion Function({
      required String id,
      Value<String?> projectId,
      required String title,
      required String path,
      Value<String?> galleryUri,
      required int durationMs,
      required int sizeBytes,
      required int width,
      required int height,
      Value<String?> thumbnailPath,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$ExportsTableUpdateCompanionBuilder =
    ExportsCompanion Function({
      Value<String> id,
      Value<String?> projectId,
      Value<String> title,
      Value<String> path,
      Value<String?> galleryUri,
      Value<int> durationMs,
      Value<int> sizeBytes,
      Value<int> width,
      Value<int> height,
      Value<String?> thumbnailPath,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

final class $$ExportsTableReferences extends BaseReferences<_$AppDatabase, $ExportsTable, ExportRow> {
  $$ExportsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ProjectsTable _projectIdTable(_$AppDatabase db) =>
      db.projects.createAlias('exports__project_id__projects__id');

  $$ProjectsTableProcessedTableManager? get projectId {
    final $_column = $_itemColumn<String>('project_id');
    if ($_column == null) return null;
    final manager = $$ProjectsTableTableManager($_db, $_db.projects).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_projectIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(manager.$state.copyWith(prefetchedData: [item]));
  }
}

class $$ExportsTableFilterComposer extends Composer<_$AppDatabase, $ExportsTable> {
  $$ExportsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get path => $composableBuilder(column: $table.path, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get galleryUri =>
      $composableBuilder(column: $table.galleryUri, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get durationMs =>
      $composableBuilder(column: $table.durationMs, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get width => $composableBuilder(column: $table.width, builder: (column) => ColumnFilters(column));

  ColumnFilters<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get thumbnailPath =>
      $composableBuilder(column: $table.thumbnailPath, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));

  $$ProjectsTableFilterComposer get projectId {
    final $$ProjectsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableFilterComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$ExportsTableOrderingComposer extends Composer<_$AppDatabase, $ExportsTable> {
  $$ExportsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get path =>
      $composableBuilder(column: $table.path, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get galleryUri =>
      $composableBuilder(column: $table.galleryUri, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get durationMs =>
      $composableBuilder(column: $table.durationMs, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get width =>
      $composableBuilder(column: $table.width, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<int> get height =>
      $composableBuilder(column: $table.height, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get thumbnailPath =>
      $composableBuilder(column: $table.thumbnailPath, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));

  $$ProjectsTableOrderingComposer get projectId {
    final $$ProjectsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableOrderingComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$ExportsTableAnnotationComposer extends Composer<_$AppDatabase, $ExportsTable> {
  $$ExportsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title => $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get path => $composableBuilder(column: $table.path, builder: (column) => column);

  GeneratedColumn<String> get galleryUri => $composableBuilder(column: $table.galleryUri, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(column: $table.durationMs, builder: (column) => column);

  GeneratedColumn<int> get sizeBytes => $composableBuilder(column: $table.sizeBytes, builder: (column) => column);

  GeneratedColumn<int> get width => $composableBuilder(column: $table.width, builder: (column) => column);

  GeneratedColumn<int> get height => $composableBuilder(column: $table.height, builder: (column) => column);

  GeneratedColumn<String> get thumbnailPath =>
      $composableBuilder(column: $table.thumbnailPath, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);

  $$ProjectsTableAnnotationComposer get projectId {
    final $$ProjectsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.projectId,
      referencedTable: $db.projects,
      getReferencedColumn: (t) => t.id,
      builder:
          (joinBuilder, {$addJoinBuilderToRootComposer, $removeJoinBuilderFromRootComposer}) =>
              $$ProjectsTableAnnotationComposer(
                $db: $db,
                $table: $db.projects,
                $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
                joinBuilder: joinBuilder,
                $removeJoinBuilderFromRootComposer: $removeJoinBuilderFromRootComposer,
              ),
    );
    return composer;
  }
}

class $$ExportsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ExportsTable,
          ExportRow,
          $$ExportsTableFilterComposer,
          $$ExportsTableOrderingComposer,
          $$ExportsTableAnnotationComposer,
          $$ExportsTableCreateCompanionBuilder,
          $$ExportsTableUpdateCompanionBuilder,
          (ExportRow, $$ExportsTableReferences),
          ExportRow,
          PrefetchHooks Function({bool projectId})
        > {
  $$ExportsTableTableManager(_$AppDatabase db, $ExportsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$ExportsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$ExportsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$ExportsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String?> projectId = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<String?> galleryUri = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<int> sizeBytes = const Value.absent(),
                Value<int> width = const Value.absent(),
                Value<int> height = const Value.absent(),
                Value<String?> thumbnailPath = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ExportsCompanion(
                id: id,
                projectId: projectId,
                title: title,
                path: path,
                galleryUri: galleryUri,
                durationMs: durationMs,
                sizeBytes: sizeBytes,
                width: width,
                height: height,
                thumbnailPath: thumbnailPath,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String?> projectId = const Value.absent(),
                required String title,
                required String path,
                Value<String?> galleryUri = const Value.absent(),
                required int durationMs,
                required int sizeBytes,
                required int width,
                required int height,
                Value<String?> thumbnailPath = const Value.absent(),
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => ExportsCompanion.insert(
                id: id,
                projectId: projectId,
                title: title,
                path: path,
                galleryUri: galleryUri,
                durationMs: durationMs,
                sizeBytes: sizeBytes,
                width: width,
                height: height,
                thumbnailPath: thumbnailPath,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (e.readTable<$ExportsTable, ExportRow>(table), $$ExportsTableReferences(db, table, e)),
                      )
                      .toList(),
          prefetchHooksCallback: ({projectId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins: <
                T extends TableManagerState<
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic,
                  dynamic
                >
              >(state) {
                if (projectId) {
                  state =
                      state.withJoin(
                            currentTable: table,
                            currentColumn: table.projectId,
                            referencedTable: $$ExportsTableReferences._projectIdTable(db),
                            referencedColumn: $$ExportsTableReferences._projectIdTable(db).id,
                          )
                          as T;
                }

                return state;
              },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ExportsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ExportsTable,
      ExportRow,
      $$ExportsTableFilterComposer,
      $$ExportsTableOrderingComposer,
      $$ExportsTableAnnotationComposer,
      $$ExportsTableCreateCompanionBuilder,
      $$ExportsTableUpdateCompanionBuilder,
      (ExportRow, $$ExportsTableReferences),
      ExportRow,
      PrefetchHooks Function({bool projectId})
    >;
typedef $$SavedStylesTableCreateCompanionBuilder =
    SavedStylesCompanion Function({
      required String id,
      required String name,
      required String profileJson,
      required DateTime createdAt,
      Value<int> rowid,
    });
typedef $$SavedStylesTableUpdateCompanionBuilder =
    SavedStylesCompanion Function({
      Value<String> id,
      Value<String> name,
      Value<String> profileJson,
      Value<DateTime> createdAt,
      Value<int> rowid,
    });

class $$SavedStylesTableFilterComposer extends Composer<_$AppDatabase, $SavedStylesTable> {
  $$SavedStylesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get name => $composableBuilder(column: $table.name, builder: (column) => ColumnFilters(column));

  ColumnFilters<String> get profileJson =>
      $composableBuilder(column: $table.profileJson, builder: (column) => ColumnFilters(column));

  ColumnFilters<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnFilters(column));
}

class $$SavedStylesTableOrderingComposer extends Composer<_$AppDatabase, $SavedStylesTable> {
  $$SavedStylesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(column: $table.id, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<String> get profileJson =>
      $composableBuilder(column: $table.profileJson, builder: (column) => ColumnOrderings(column));

  ColumnOrderings<DateTime> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => ColumnOrderings(column));
}

class $$SavedStylesTableAnnotationComposer extends Composer<_$AppDatabase, $SavedStylesTable> {
  $$SavedStylesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id => $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get name => $composableBuilder(column: $table.name, builder: (column) => column);

  GeneratedColumn<String> get profileJson =>
      $composableBuilder(column: $table.profileJson, builder: (column) => column);

  GeneratedColumn<DateTime> get createdAt => $composableBuilder(column: $table.createdAt, builder: (column) => column);
}

class $$SavedStylesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $SavedStylesTable,
          SavedStyleRow,
          $$SavedStylesTableFilterComposer,
          $$SavedStylesTableOrderingComposer,
          $$SavedStylesTableAnnotationComposer,
          $$SavedStylesTableCreateCompanionBuilder,
          $$SavedStylesTableUpdateCompanionBuilder,
          (SavedStyleRow, BaseReferences<_$AppDatabase, $SavedStylesTable, SavedStyleRow>),
          SavedStyleRow,
          PrefetchHooks Function()
        > {
  $$SavedStylesTableTableManager(_$AppDatabase db, $SavedStylesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () => $$SavedStylesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () => $$SavedStylesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () => $$SavedStylesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> name = const Value.absent(),
                Value<String> profileJson = const Value.absent(),
                Value<DateTime> createdAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => SavedStylesCompanion(
                id: id,
                name: name,
                profileJson: profileJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String name,
                required String profileJson,
                required DateTime createdAt,
                Value<int> rowid = const Value.absent(),
              }) => SavedStylesCompanion.insert(
                id: id,
                name: name,
                profileJson: profileJson,
                createdAt: createdAt,
                rowid: rowid,
              ),
          withReferenceMapper:
              (p0) =>
                  p0
                      .map(
                        (e) => (
                          e.readTable<$SavedStylesTable, SavedStyleRow>(table),
                          BaseReferences<_$AppDatabase, $SavedStylesTable, SavedStyleRow>(db, table, e),
                        ),
                      )
                      .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$SavedStylesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $SavedStylesTable,
      SavedStyleRow,
      $$SavedStylesTableFilterComposer,
      $$SavedStylesTableOrderingComposer,
      $$SavedStylesTableAnnotationComposer,
      $$SavedStylesTableCreateCompanionBuilder,
      $$SavedStylesTableUpdateCompanionBuilder,
      (SavedStyleRow, BaseReferences<_$AppDatabase, $SavedStylesTable, SavedStyleRow>),
      SavedStyleRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$ProjectsTableTableManager get projects => $$ProjectsTableTableManager(_db, _db.projects);
  $$ClipsTableTableManager get clips => $$ClipsTableTableManager(_db, _db.clips);
  $$AnalysisResultsTableTableManager get analysisResults =>
      $$AnalysisResultsTableTableManager(_db, _db.analysisResults);
  $$SuggestionsTableTableManager get suggestions => $$SuggestionsTableTableManager(_db, _db.suggestions);
  $$EditDocsTableTableManager get editDocs => $$EditDocsTableTableManager(_db, _db.editDocs);
  $$ExportsTableTableManager get exports => $$ExportsTableTableManager(_db, _db.exports);
  $$SavedStylesTableTableManager get savedStyles => $$SavedStylesTableTableManager(_db, _db.savedStyles);
}
