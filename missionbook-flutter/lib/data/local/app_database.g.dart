// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $GoalsTable extends Goals with TableInfo<$GoalsTable, GoalRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GoalsTable(this.attachedDatabase, [this._alias]);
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
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(title)) > 0)',
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _whyMeta = const VerificationMeta('why');
  @override
  late final GeneratedColumn<String> why = GeneratedColumn<String>(
    'why',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _desireLevelMeta = const VerificationMeta(
    'desireLevel',
  );
  @override
  late final GeneratedColumn<int> desireLevel = GeneratedColumn<int>(
    'desire_level',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints: 'CHECK (desire_level BETWEEN 1 AND 5)',
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('ACTIVE'),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    description,
    why,
    desireLevel,
    status,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'goals';
  @override
  VerificationContext validateIntegrity(
    Insertable<GoalRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('why')) {
      context.handle(
        _whyMeta,
        why.isAcceptableOrUnknown(data['why']!, _whyMeta),
      );
    }
    if (data.containsKey('desire_level')) {
      context.handle(
        _desireLevelMeta,
        desireLevel.isAcceptableOrUnknown(
          data['desire_level']!,
          _desireLevelMeta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  GoalRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GoalRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      why: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}why'],
      ),
      desireLevel: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}desire_level'],
      ),
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $GoalsTable createAlias(String alias) {
    return $GoalsTable(attachedDatabase, alias);
  }
}

class GoalRow extends DataClass implements Insertable<GoalRow> {
  final String id;
  final String title;
  final String? description;
  final String? why;
  final int? desireLevel;
  final String status;
  final int createdAt;
  final int updatedAt;
  const GoalRow({
    required this.id,
    required this.title,
    this.description,
    this.why,
    this.desireLevel,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    if (!nullToAbsent || why != null) {
      map['why'] = Variable<String>(why);
    }
    if (!nullToAbsent || desireLevel != null) {
      map['desire_level'] = Variable<int>(desireLevel);
    }
    map['status'] = Variable<String>(status);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  GoalsCompanion toCompanion(bool nullToAbsent) {
    return GoalsCompanion(
      id: Value(id),
      title: Value(title),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      why: why == null && nullToAbsent ? const Value.absent() : Value(why),
      desireLevel: desireLevel == null && nullToAbsent
          ? const Value.absent()
          : Value(desireLevel),
      status: Value(status),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory GoalRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GoalRow(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      description: serializer.fromJson<String?>(json['description']),
      why: serializer.fromJson<String?>(json['why']),
      desireLevel: serializer.fromJson<int?>(json['desireLevel']),
      status: serializer.fromJson<String>(json['status']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'description': serializer.toJson<String?>(description),
      'why': serializer.toJson<String?>(why),
      'desireLevel': serializer.toJson<int?>(desireLevel),
      'status': serializer.toJson<String>(status),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  GoalRow copyWith({
    String? id,
    String? title,
    Value<String?> description = const Value.absent(),
    Value<String?> why = const Value.absent(),
    Value<int?> desireLevel = const Value.absent(),
    String? status,
    int? createdAt,
    int? updatedAt,
  }) => GoalRow(
    id: id ?? this.id,
    title: title ?? this.title,
    description: description.present ? description.value : this.description,
    why: why.present ? why.value : this.why,
    desireLevel: desireLevel.present ? desireLevel.value : this.desireLevel,
    status: status ?? this.status,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  GoalRow copyWithCompanion(GoalsCompanion data) {
    return GoalRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present
          ? data.description.value
          : this.description,
      why: data.why.present ? data.why.value : this.why,
      desireLevel: data.desireLevel.present
          ? data.desireLevel.value
          : this.desireLevel,
      status: data.status.present ? data.status.value : this.status,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GoalRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('why: $why, ')
          ..write('desireLevel: $desireLevel, ')
          ..write('status: $status, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    description,
    why,
    desireLevel,
    status,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GoalRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.description == this.description &&
          other.why == this.why &&
          other.desireLevel == this.desireLevel &&
          other.status == this.status &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class GoalsCompanion extends UpdateCompanion<GoalRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String?> description;
  final Value<String?> why;
  final Value<int?> desireLevel;
  final Value<String> status;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const GoalsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.description = const Value.absent(),
    this.why = const Value.absent(),
    this.desireLevel = const Value.absent(),
    this.status = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GoalsCompanion.insert({
    required String id,
    required String title,
    this.description = const Value.absent(),
    this.why = const Value.absent(),
    this.desireLevel = const Value.absent(),
    this.status = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<GoalRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? description,
    Expression<String>? why,
    Expression<int>? desireLevel,
    Expression<String>? status,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (why != null) 'why': why,
      if (desireLevel != null) 'desire_level': desireLevel,
      if (status != null) 'status': status,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GoalsCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String?>? description,
    Value<String?>? why,
    Value<int?>? desireLevel,
    Value<String>? status,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return GoalsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      why: why ?? this.why,
      desireLevel: desireLevel ?? this.desireLevel,
      status: status ?? this.status,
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
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (why.present) {
      map['why'] = Variable<String>(why.value);
    }
    if (desireLevel.present) {
      map['desire_level'] = Variable<int>(desireLevel.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GoalsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('why: $why, ')
          ..write('desireLevel: $desireLevel, ')
          ..write('status: $status, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $GoalNodesTable extends GoalNodes
    with TableInfo<$GoalNodesTable, GoalNodeRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $GoalNodesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
  );
  static const VerificationMeta _parentNodeIdMeta = const VerificationMeta(
    'parentNodeId',
  );
  @override
  late final GeneratedColumn<String> parentNodeId = GeneratedColumn<String>(
    'parent_node_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (length(trim(title)) > 0)',
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _orderIndexMeta = const VerificationMeta(
    'orderIndex',
  );
  @override
  late final GeneratedColumn<int> orderIndex = GeneratedColumn<int>(
    'order_index',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (order_index >= 0)',
  );
  static const VerificationMeta _archivedAtMeta = const VerificationMeta(
    'archivedAt',
  );
  @override
  late final GeneratedColumn<int> archivedAt = GeneratedColumn<int>(
    'archived_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    goalId,
    parentNodeId,
    title,
    description,
    orderIndex,
    archivedAt,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'goal_nodes';
  @override
  VerificationContext validateIntegrity(
    Insertable<GoalNodeRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    } else if (isInserting) {
      context.missing(_goalIdMeta);
    }
    if (data.containsKey('parent_node_id')) {
      context.handle(
        _parentNodeIdMeta,
        parentNodeId.isAcceptableOrUnknown(
          data['parent_node_id']!,
          _parentNodeIdMeta,
        ),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('order_index')) {
      context.handle(
        _orderIndexMeta,
        orderIndex.isAcceptableOrUnknown(data['order_index']!, _orderIndexMeta),
      );
    } else if (isInserting) {
      context.missing(_orderIndexMeta);
    }
    if (data.containsKey('archived_at')) {
      context.handle(
        _archivedAtMeta,
        archivedAt.isAcceptableOrUnknown(data['archived_at']!, _archivedAtMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  GoalNodeRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return GoalNodeRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      )!,
      parentNodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}parent_node_id'],
      ),
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      orderIndex: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}order_index'],
      )!,
      archivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}archived_at'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $GoalNodesTable createAlias(String alias) {
    return $GoalNodesTable(attachedDatabase, alias);
  }
}

class GoalNodeRow extends DataClass implements Insertable<GoalNodeRow> {
  final String id;
  final String goalId;
  final String? parentNodeId;
  final String title;
  final String? description;
  final int orderIndex;
  final int? archivedAt;
  final int createdAt;
  final int updatedAt;
  const GoalNodeRow({
    required this.id,
    required this.goalId,
    this.parentNodeId,
    required this.title,
    this.description,
    required this.orderIndex,
    this.archivedAt,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['goal_id'] = Variable<String>(goalId);
    if (!nullToAbsent || parentNodeId != null) {
      map['parent_node_id'] = Variable<String>(parentNodeId);
    }
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    map['order_index'] = Variable<int>(orderIndex);
    if (!nullToAbsent || archivedAt != null) {
      map['archived_at'] = Variable<int>(archivedAt);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  GoalNodesCompanion toCompanion(bool nullToAbsent) {
    return GoalNodesCompanion(
      id: Value(id),
      goalId: Value(goalId),
      parentNodeId: parentNodeId == null && nullToAbsent
          ? const Value.absent()
          : Value(parentNodeId),
      title: Value(title),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      orderIndex: Value(orderIndex),
      archivedAt: archivedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(archivedAt),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory GoalNodeRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return GoalNodeRow(
      id: serializer.fromJson<String>(json['id']),
      goalId: serializer.fromJson<String>(json['goalId']),
      parentNodeId: serializer.fromJson<String?>(json['parentNodeId']),
      title: serializer.fromJson<String>(json['title']),
      description: serializer.fromJson<String?>(json['description']),
      orderIndex: serializer.fromJson<int>(json['orderIndex']),
      archivedAt: serializer.fromJson<int?>(json['archivedAt']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'goalId': serializer.toJson<String>(goalId),
      'parentNodeId': serializer.toJson<String?>(parentNodeId),
      'title': serializer.toJson<String>(title),
      'description': serializer.toJson<String?>(description),
      'orderIndex': serializer.toJson<int>(orderIndex),
      'archivedAt': serializer.toJson<int?>(archivedAt),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  GoalNodeRow copyWith({
    String? id,
    String? goalId,
    Value<String?> parentNodeId = const Value.absent(),
    String? title,
    Value<String?> description = const Value.absent(),
    int? orderIndex,
    Value<int?> archivedAt = const Value.absent(),
    int? createdAt,
    int? updatedAt,
  }) => GoalNodeRow(
    id: id ?? this.id,
    goalId: goalId ?? this.goalId,
    parentNodeId: parentNodeId.present ? parentNodeId.value : this.parentNodeId,
    title: title ?? this.title,
    description: description.present ? description.value : this.description,
    orderIndex: orderIndex ?? this.orderIndex,
    archivedAt: archivedAt.present ? archivedAt.value : this.archivedAt,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  GoalNodeRow copyWithCompanion(GoalNodesCompanion data) {
    return GoalNodeRow(
      id: data.id.present ? data.id.value : this.id,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      parentNodeId: data.parentNodeId.present
          ? data.parentNodeId.value
          : this.parentNodeId,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present
          ? data.description.value
          : this.description,
      orderIndex: data.orderIndex.present
          ? data.orderIndex.value
          : this.orderIndex,
      archivedAt: data.archivedAt.present
          ? data.archivedAt.value
          : this.archivedAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('GoalNodeRow(')
          ..write('id: $id, ')
          ..write('goalId: $goalId, ')
          ..write('parentNodeId: $parentNodeId, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('orderIndex: $orderIndex, ')
          ..write('archivedAt: $archivedAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    goalId,
    parentNodeId,
    title,
    description,
    orderIndex,
    archivedAt,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is GoalNodeRow &&
          other.id == this.id &&
          other.goalId == this.goalId &&
          other.parentNodeId == this.parentNodeId &&
          other.title == this.title &&
          other.description == this.description &&
          other.orderIndex == this.orderIndex &&
          other.archivedAt == this.archivedAt &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class GoalNodesCompanion extends UpdateCompanion<GoalNodeRow> {
  final Value<String> id;
  final Value<String> goalId;
  final Value<String?> parentNodeId;
  final Value<String> title;
  final Value<String?> description;
  final Value<int> orderIndex;
  final Value<int?> archivedAt;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const GoalNodesCompanion({
    this.id = const Value.absent(),
    this.goalId = const Value.absent(),
    this.parentNodeId = const Value.absent(),
    this.title = const Value.absent(),
    this.description = const Value.absent(),
    this.orderIndex = const Value.absent(),
    this.archivedAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  GoalNodesCompanion.insert({
    required String id,
    required String goalId,
    this.parentNodeId = const Value.absent(),
    required String title,
    this.description = const Value.absent(),
    required int orderIndex,
    this.archivedAt = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       goalId = Value(goalId),
       title = Value(title),
       orderIndex = Value(orderIndex),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<GoalNodeRow> custom({
    Expression<String>? id,
    Expression<String>? goalId,
    Expression<String>? parentNodeId,
    Expression<String>? title,
    Expression<String>? description,
    Expression<int>? orderIndex,
    Expression<int>? archivedAt,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (goalId != null) 'goal_id': goalId,
      if (parentNodeId != null) 'parent_node_id': parentNodeId,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (orderIndex != null) 'order_index': orderIndex,
      if (archivedAt != null) 'archived_at': archivedAt,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  GoalNodesCompanion copyWith({
    Value<String>? id,
    Value<String>? goalId,
    Value<String?>? parentNodeId,
    Value<String>? title,
    Value<String?>? description,
    Value<int>? orderIndex,
    Value<int?>? archivedAt,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return GoalNodesCompanion(
      id: id ?? this.id,
      goalId: goalId ?? this.goalId,
      parentNodeId: parentNodeId ?? this.parentNodeId,
      title: title ?? this.title,
      description: description ?? this.description,
      orderIndex: orderIndex ?? this.orderIndex,
      archivedAt: archivedAt ?? this.archivedAt,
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
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (parentNodeId.present) {
      map['parent_node_id'] = Variable<String>(parentNodeId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (orderIndex.present) {
      map['order_index'] = Variable<int>(orderIndex.value);
    }
    if (archivedAt.present) {
      map['archived_at'] = Variable<int>(archivedAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('GoalNodesCompanion(')
          ..write('id: $id, ')
          ..write('goalId: $goalId, ')
          ..write('parentNodeId: $parentNodeId, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('orderIndex: $orderIndex, ')
          ..write('archivedAt: $archivedAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MissionsTable extends Missions
    with TableInfo<$MissionsTable, MissionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MissionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
  );
  static const VerificationMeta _goalNodeIdMeta = const VerificationMeta(
    'goalNodeId',
  );
  @override
  late final GeneratedColumn<String> goalNodeId = GeneratedColumn<String>(
    'goal_node_id',
    aliasedName,
    true,
    check: () => const CustomExpression<bool>(
      'goal_node_id IS NULL OR goal_id IS NOT NULL',
    ),
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goal_nodes (id)',
    ),
  );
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
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _locationMeta = const VerificationMeta(
    'location',
  );
  @override
  late final GeneratedColumn<String> location = GeneratedColumn<String>(
    'location',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _whyMeta = const VerificationMeta('why');
  @override
  late final GeneratedColumn<String> why = GeneratedColumn<String>(
    'why',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _verificationPolicyMeta =
      const VerificationMeta('verificationPolicy');
  @override
  late final GeneratedColumn<String> verificationPolicy =
      GeneratedColumn<String>(
        'verification_policy',
        aliasedName,
        false,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultValue: const Constant('SELF_REPORT'),
      );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _cancelledAtMeta = const VerificationMeta(
    'cancelledAt',
  );
  @override
  late final GeneratedColumn<int> cancelledAt = GeneratedColumn<int>(
    'cancelled_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _evidenceWaivedAtMeta = const VerificationMeta(
    'evidenceWaivedAt',
  );
  @override
  late final GeneratedColumn<int> evidenceWaivedAt = GeneratedColumn<int>(
    'evidence_waived_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _sourceMissionIdMeta = const VerificationMeta(
    'sourceMissionId',
  );
  @override
  late final GeneratedColumn<String> sourceMissionId = GeneratedColumn<String>(
    'source_mission_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _relationTypeMeta = const VerificationMeta(
    'relationType',
  );
  @override
  late final GeneratedColumn<String> relationType = GeneratedColumn<String>(
    'relation_type',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints:
        'NULL CHECK (relation_type IS NULL OR relation_type = \'RETRY\')',
  );
  @override
  List<GeneratedColumn> get $columns => [
    goalId,
    goalNodeId,
    id,
    title,
    description,
    location,
    why,
    verificationPolicy,
    createdAt,
    updatedAt,
    cancelledAt,
    evidenceWaivedAt,
    sourceMissionId,
    relationType,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'missions';
  @override
  VerificationContext validateIntegrity(
    Insertable<MissionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('goal_node_id')) {
      context.handle(
        _goalNodeIdMeta,
        goalNodeId.isAcceptableOrUnknown(
          data['goal_node_id']!,
          _goalNodeIdMeta,
        ),
      );
    }
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    }
    if (data.containsKey('location')) {
      context.handle(
        _locationMeta,
        location.isAcceptableOrUnknown(data['location']!, _locationMeta),
      );
    }
    if (data.containsKey('why')) {
      context.handle(
        _whyMeta,
        why.isAcceptableOrUnknown(data['why']!, _whyMeta),
      );
    }
    if (data.containsKey('verification_policy')) {
      context.handle(
        _verificationPolicyMeta,
        verificationPolicy.isAcceptableOrUnknown(
          data['verification_policy']!,
          _verificationPolicyMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('cancelled_at')) {
      context.handle(
        _cancelledAtMeta,
        cancelledAt.isAcceptableOrUnknown(
          data['cancelled_at']!,
          _cancelledAtMeta,
        ),
      );
    }
    if (data.containsKey('evidence_waived_at')) {
      context.handle(
        _evidenceWaivedAtMeta,
        evidenceWaivedAt.isAcceptableOrUnknown(
          data['evidence_waived_at']!,
          _evidenceWaivedAtMeta,
        ),
      );
    }
    if (data.containsKey('source_mission_id')) {
      context.handle(
        _sourceMissionIdMeta,
        sourceMissionId.isAcceptableOrUnknown(
          data['source_mission_id']!,
          _sourceMissionIdMeta,
        ),
      );
    }
    if (data.containsKey('relation_type')) {
      context.handle(
        _relationTypeMeta,
        relationType.isAcceptableOrUnknown(
          data['relation_type']!,
          _relationTypeMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  MissionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MissionRow(
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      goalNodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_node_id'],
      ),
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      ),
      location: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}location'],
      ),
      why: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}why'],
      ),
      verificationPolicy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}verification_policy'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
      cancelledAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}cancelled_at'],
      ),
      evidenceWaivedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}evidence_waived_at'],
      ),
      sourceMissionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_mission_id'],
      ),
      relationType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}relation_type'],
      ),
    );
  }

  @override
  $MissionsTable createAlias(String alias) {
    return $MissionsTable(attachedDatabase, alias);
  }
}

class MissionRow extends DataClass implements Insertable<MissionRow> {
  final String? goalId;
  final String? goalNodeId;
  final String id;
  final String title;
  final String? description;
  final String? location;
  final String? why;
  final String verificationPolicy;
  final int createdAt;
  final int updatedAt;
  final int? cancelledAt;
  final int? evidenceWaivedAt;
  final String? sourceMissionId;
  final String? relationType;
  const MissionRow({
    this.goalId,
    this.goalNodeId,
    required this.id,
    required this.title,
    this.description,
    this.location,
    this.why,
    required this.verificationPolicy,
    required this.createdAt,
    required this.updatedAt,
    this.cancelledAt,
    this.evidenceWaivedAt,
    this.sourceMissionId,
    this.relationType,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    if (!nullToAbsent || goalNodeId != null) {
      map['goal_node_id'] = Variable<String>(goalNodeId);
    }
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    if (!nullToAbsent || description != null) {
      map['description'] = Variable<String>(description);
    }
    if (!nullToAbsent || location != null) {
      map['location'] = Variable<String>(location);
    }
    if (!nullToAbsent || why != null) {
      map['why'] = Variable<String>(why);
    }
    map['verification_policy'] = Variable<String>(verificationPolicy);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    if (!nullToAbsent || cancelledAt != null) {
      map['cancelled_at'] = Variable<int>(cancelledAt);
    }
    if (!nullToAbsent || evidenceWaivedAt != null) {
      map['evidence_waived_at'] = Variable<int>(evidenceWaivedAt);
    }
    if (!nullToAbsent || sourceMissionId != null) {
      map['source_mission_id'] = Variable<String>(sourceMissionId);
    }
    if (!nullToAbsent || relationType != null) {
      map['relation_type'] = Variable<String>(relationType);
    }
    return map;
  }

  MissionsCompanion toCompanion(bool nullToAbsent) {
    return MissionsCompanion(
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      goalNodeId: goalNodeId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalNodeId),
      id: Value(id),
      title: Value(title),
      description: description == null && nullToAbsent
          ? const Value.absent()
          : Value(description),
      location: location == null && nullToAbsent
          ? const Value.absent()
          : Value(location),
      why: why == null && nullToAbsent ? const Value.absent() : Value(why),
      verificationPolicy: Value(verificationPolicy),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      cancelledAt: cancelledAt == null && nullToAbsent
          ? const Value.absent()
          : Value(cancelledAt),
      evidenceWaivedAt: evidenceWaivedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(evidenceWaivedAt),
      sourceMissionId: sourceMissionId == null && nullToAbsent
          ? const Value.absent()
          : Value(sourceMissionId),
      relationType: relationType == null && nullToAbsent
          ? const Value.absent()
          : Value(relationType),
    );
  }

  factory MissionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MissionRow(
      goalId: serializer.fromJson<String?>(json['goalId']),
      goalNodeId: serializer.fromJson<String?>(json['goalNodeId']),
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      description: serializer.fromJson<String?>(json['description']),
      location: serializer.fromJson<String?>(json['location']),
      why: serializer.fromJson<String?>(json['why']),
      verificationPolicy: serializer.fromJson<String>(
        json['verificationPolicy'],
      ),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
      cancelledAt: serializer.fromJson<int?>(json['cancelledAt']),
      evidenceWaivedAt: serializer.fromJson<int?>(json['evidenceWaivedAt']),
      sourceMissionId: serializer.fromJson<String?>(json['sourceMissionId']),
      relationType: serializer.fromJson<String?>(json['relationType']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'goalId': serializer.toJson<String?>(goalId),
      'goalNodeId': serializer.toJson<String?>(goalNodeId),
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'description': serializer.toJson<String?>(description),
      'location': serializer.toJson<String?>(location),
      'why': serializer.toJson<String?>(why),
      'verificationPolicy': serializer.toJson<String>(verificationPolicy),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
      'cancelledAt': serializer.toJson<int?>(cancelledAt),
      'evidenceWaivedAt': serializer.toJson<int?>(evidenceWaivedAt),
      'sourceMissionId': serializer.toJson<String?>(sourceMissionId),
      'relationType': serializer.toJson<String?>(relationType),
    };
  }

  MissionRow copyWith({
    Value<String?> goalId = const Value.absent(),
    Value<String?> goalNodeId = const Value.absent(),
    String? id,
    String? title,
    Value<String?> description = const Value.absent(),
    Value<String?> location = const Value.absent(),
    Value<String?> why = const Value.absent(),
    String? verificationPolicy,
    int? createdAt,
    int? updatedAt,
    Value<int?> cancelledAt = const Value.absent(),
    Value<int?> evidenceWaivedAt = const Value.absent(),
    Value<String?> sourceMissionId = const Value.absent(),
    Value<String?> relationType = const Value.absent(),
  }) => MissionRow(
    goalId: goalId.present ? goalId.value : this.goalId,
    goalNodeId: goalNodeId.present ? goalNodeId.value : this.goalNodeId,
    id: id ?? this.id,
    title: title ?? this.title,
    description: description.present ? description.value : this.description,
    location: location.present ? location.value : this.location,
    why: why.present ? why.value : this.why,
    verificationPolicy: verificationPolicy ?? this.verificationPolicy,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    cancelledAt: cancelledAt.present ? cancelledAt.value : this.cancelledAt,
    evidenceWaivedAt: evidenceWaivedAt.present
        ? evidenceWaivedAt.value
        : this.evidenceWaivedAt,
    sourceMissionId: sourceMissionId.present
        ? sourceMissionId.value
        : this.sourceMissionId,
    relationType: relationType.present ? relationType.value : this.relationType,
  );
  MissionRow copyWithCompanion(MissionsCompanion data) {
    return MissionRow(
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      goalNodeId: data.goalNodeId.present
          ? data.goalNodeId.value
          : this.goalNodeId,
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      description: data.description.present
          ? data.description.value
          : this.description,
      location: data.location.present ? data.location.value : this.location,
      why: data.why.present ? data.why.value : this.why,
      verificationPolicy: data.verificationPolicy.present
          ? data.verificationPolicy.value
          : this.verificationPolicy,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      cancelledAt: data.cancelledAt.present
          ? data.cancelledAt.value
          : this.cancelledAt,
      evidenceWaivedAt: data.evidenceWaivedAt.present
          ? data.evidenceWaivedAt.value
          : this.evidenceWaivedAt,
      sourceMissionId: data.sourceMissionId.present
          ? data.sourceMissionId.value
          : this.sourceMissionId,
      relationType: data.relationType.present
          ? data.relationType.value
          : this.relationType,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MissionRow(')
          ..write('goalId: $goalId, ')
          ..write('goalNodeId: $goalNodeId, ')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('location: $location, ')
          ..write('why: $why, ')
          ..write('verificationPolicy: $verificationPolicy, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('cancelledAt: $cancelledAt, ')
          ..write('evidenceWaivedAt: $evidenceWaivedAt, ')
          ..write('sourceMissionId: $sourceMissionId, ')
          ..write('relationType: $relationType')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    goalId,
    goalNodeId,
    id,
    title,
    description,
    location,
    why,
    verificationPolicy,
    createdAt,
    updatedAt,
    cancelledAt,
    evidenceWaivedAt,
    sourceMissionId,
    relationType,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MissionRow &&
          other.goalId == this.goalId &&
          other.goalNodeId == this.goalNodeId &&
          other.id == this.id &&
          other.title == this.title &&
          other.description == this.description &&
          other.location == this.location &&
          other.why == this.why &&
          other.verificationPolicy == this.verificationPolicy &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.cancelledAt == this.cancelledAt &&
          other.evidenceWaivedAt == this.evidenceWaivedAt &&
          other.sourceMissionId == this.sourceMissionId &&
          other.relationType == this.relationType);
}

class MissionsCompanion extends UpdateCompanion<MissionRow> {
  final Value<String?> goalId;
  final Value<String?> goalNodeId;
  final Value<String> id;
  final Value<String> title;
  final Value<String?> description;
  final Value<String?> location;
  final Value<String?> why;
  final Value<String> verificationPolicy;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int?> cancelledAt;
  final Value<int?> evidenceWaivedAt;
  final Value<String?> sourceMissionId;
  final Value<String?> relationType;
  final Value<int> rowid;
  const MissionsCompanion({
    this.goalId = const Value.absent(),
    this.goalNodeId = const Value.absent(),
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.description = const Value.absent(),
    this.location = const Value.absent(),
    this.why = const Value.absent(),
    this.verificationPolicy = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.cancelledAt = const Value.absent(),
    this.evidenceWaivedAt = const Value.absent(),
    this.sourceMissionId = const Value.absent(),
    this.relationType = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MissionsCompanion.insert({
    this.goalId = const Value.absent(),
    this.goalNodeId = const Value.absent(),
    required String id,
    required String title,
    this.description = const Value.absent(),
    this.location = const Value.absent(),
    this.why = const Value.absent(),
    this.verificationPolicy = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.cancelledAt = const Value.absent(),
    this.evidenceWaivedAt = const Value.absent(),
    this.sourceMissionId = const Value.absent(),
    this.relationType = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<MissionRow> custom({
    Expression<String>? goalId,
    Expression<String>? goalNodeId,
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? description,
    Expression<String>? location,
    Expression<String>? why,
    Expression<String>? verificationPolicy,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? cancelledAt,
    Expression<int>? evidenceWaivedAt,
    Expression<String>? sourceMissionId,
    Expression<String>? relationType,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (goalId != null) 'goal_id': goalId,
      if (goalNodeId != null) 'goal_node_id': goalNodeId,
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (description != null) 'description': description,
      if (location != null) 'location': location,
      if (why != null) 'why': why,
      if (verificationPolicy != null) 'verification_policy': verificationPolicy,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (cancelledAt != null) 'cancelled_at': cancelledAt,
      if (evidenceWaivedAt != null) 'evidence_waived_at': evidenceWaivedAt,
      if (sourceMissionId != null) 'source_mission_id': sourceMissionId,
      if (relationType != null) 'relation_type': relationType,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MissionsCompanion copyWith({
    Value<String?>? goalId,
    Value<String?>? goalNodeId,
    Value<String>? id,
    Value<String>? title,
    Value<String?>? description,
    Value<String?>? location,
    Value<String?>? why,
    Value<String>? verificationPolicy,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int?>? cancelledAt,
    Value<int?>? evidenceWaivedAt,
    Value<String?>? sourceMissionId,
    Value<String?>? relationType,
    Value<int>? rowid,
  }) {
    return MissionsCompanion(
      goalId: goalId ?? this.goalId,
      goalNodeId: goalNodeId ?? this.goalNodeId,
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      location: location ?? this.location,
      why: why ?? this.why,
      verificationPolicy: verificationPolicy ?? this.verificationPolicy,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      cancelledAt: cancelledAt ?? this.cancelledAt,
      evidenceWaivedAt: evidenceWaivedAt ?? this.evidenceWaivedAt,
      sourceMissionId: sourceMissionId ?? this.sourceMissionId,
      relationType: relationType ?? this.relationType,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (goalNodeId.present) {
      map['goal_node_id'] = Variable<String>(goalNodeId.value);
    }
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (location.present) {
      map['location'] = Variable<String>(location.value);
    }
    if (why.present) {
      map['why'] = Variable<String>(why.value);
    }
    if (verificationPolicy.present) {
      map['verification_policy'] = Variable<String>(verificationPolicy.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (cancelledAt.present) {
      map['cancelled_at'] = Variable<int>(cancelledAt.value);
    }
    if (evidenceWaivedAt.present) {
      map['evidence_waived_at'] = Variable<int>(evidenceWaivedAt.value);
    }
    if (sourceMissionId.present) {
      map['source_mission_id'] = Variable<String>(sourceMissionId.value);
    }
    if (relationType.present) {
      map['relation_type'] = Variable<String>(relationType.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MissionsCompanion(')
          ..write('goalId: $goalId, ')
          ..write('goalNodeId: $goalNodeId, ')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('description: $description, ')
          ..write('location: $location, ')
          ..write('why: $why, ')
          ..write('verificationPolicy: $verificationPolicy, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('cancelledAt: $cancelledAt, ')
          ..write('evidenceWaivedAt: $evidenceWaivedAt, ')
          ..write('sourceMissionId: $sourceMissionId, ')
          ..write('relationType: $relationType, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ImportReceiptsTable extends ImportReceipts
    with TableInfo<$ImportReceiptsTable, ImportReceipt> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ImportReceiptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _schemaNameMeta = const VerificationMeta(
    'schemaName',
  );
  @override
  late final GeneratedColumn<String> schemaName = GeneratedColumn<String>(
    'schema_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _packageIdMeta = const VerificationMeta(
    'packageId',
  );
  @override
  late final GeneratedColumn<String> packageId = GeneratedColumn<String>(
    'package_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _schemaVersionMeta = const VerificationMeta(
    'schemaVersion',
  );
  @override
  late final GeneratedColumn<int> schemaVersion = GeneratedColumn<int>(
    'schema_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _payloadSha256Meta = const VerificationMeta(
    'payloadSha256',
  );
  @override
  late final GeneratedColumn<String> payloadSha256 = GeneratedColumn<String>(
    'payload_sha256',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentSha256Meta = const VerificationMeta(
    'contentSha256',
  );
  @override
  late final GeneratedColumn<String> contentSha256 = GeneratedColumn<String>(
    'content_sha256',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
  );
  static const VerificationMeta _importedAtMeta = const VerificationMeta(
    'importedAt',
  );
  @override
  late final GeneratedColumn<int> importedAt = GeneratedColumn<int>(
    'imported_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nodeCountMeta = const VerificationMeta(
    'nodeCount',
  );
  @override
  late final GeneratedColumn<int> nodeCount = GeneratedColumn<int>(
    'node_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionCountMeta = const VerificationMeta(
    'missionCount',
  );
  @override
  late final GeneratedColumn<int> missionCount = GeneratedColumn<int>(
    'mission_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    schemaName,
    packageId,
    schemaVersion,
    payloadSha256,
    contentSha256,
    goalId,
    importedAt,
    nodeCount,
    missionCount,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'import_receipts';
  @override
  VerificationContext validateIntegrity(
    Insertable<ImportReceipt> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('schema_name')) {
      context.handle(
        _schemaNameMeta,
        schemaName.isAcceptableOrUnknown(data['schema_name']!, _schemaNameMeta),
      );
    } else if (isInserting) {
      context.missing(_schemaNameMeta);
    }
    if (data.containsKey('package_id')) {
      context.handle(
        _packageIdMeta,
        packageId.isAcceptableOrUnknown(data['package_id']!, _packageIdMeta),
      );
    } else if (isInserting) {
      context.missing(_packageIdMeta);
    }
    if (data.containsKey('schema_version')) {
      context.handle(
        _schemaVersionMeta,
        schemaVersion.isAcceptableOrUnknown(
          data['schema_version']!,
          _schemaVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_schemaVersionMeta);
    }
    if (data.containsKey('payload_sha256')) {
      context.handle(
        _payloadSha256Meta,
        payloadSha256.isAcceptableOrUnknown(
          data['payload_sha256']!,
          _payloadSha256Meta,
        ),
      );
    } else if (isInserting) {
      context.missing(_payloadSha256Meta);
    }
    if (data.containsKey('content_sha256')) {
      context.handle(
        _contentSha256Meta,
        contentSha256.isAcceptableOrUnknown(
          data['content_sha256']!,
          _contentSha256Meta,
        ),
      );
    } else if (isInserting) {
      context.missing(_contentSha256Meta);
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    } else if (isInserting) {
      context.missing(_goalIdMeta);
    }
    if (data.containsKey('imported_at')) {
      context.handle(
        _importedAtMeta,
        importedAt.isAcceptableOrUnknown(data['imported_at']!, _importedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_importedAtMeta);
    }
    if (data.containsKey('node_count')) {
      context.handle(
        _nodeCountMeta,
        nodeCount.isAcceptableOrUnknown(data['node_count']!, _nodeCountMeta),
      );
    } else if (isInserting) {
      context.missing(_nodeCountMeta);
    }
    if (data.containsKey('mission_count')) {
      context.handle(
        _missionCountMeta,
        missionCount.isAcceptableOrUnknown(
          data['mission_count']!,
          _missionCountMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_missionCountMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {schemaName, packageId};
  @override
  ImportReceipt map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ImportReceipt(
      schemaName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}schema_name'],
      )!,
      packageId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}package_id'],
      )!,
      schemaVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}schema_version'],
      )!,
      payloadSha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}payload_sha256'],
      )!,
      contentSha256: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content_sha256'],
      )!,
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      )!,
      importedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}imported_at'],
      )!,
      nodeCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}node_count'],
      )!,
      missionCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}mission_count'],
      )!,
    );
  }

  @override
  $ImportReceiptsTable createAlias(String alias) {
    return $ImportReceiptsTable(attachedDatabase, alias);
  }
}

class ImportReceipt extends DataClass implements Insertable<ImportReceipt> {
  final String schemaName;
  final String packageId;
  final int schemaVersion;
  final String payloadSha256;
  final String contentSha256;
  final String goalId;
  final int importedAt;
  final int nodeCount;
  final int missionCount;
  const ImportReceipt({
    required this.schemaName,
    required this.packageId,
    required this.schemaVersion,
    required this.payloadSha256,
    required this.contentSha256,
    required this.goalId,
    required this.importedAt,
    required this.nodeCount,
    required this.missionCount,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['schema_name'] = Variable<String>(schemaName);
    map['package_id'] = Variable<String>(packageId);
    map['schema_version'] = Variable<int>(schemaVersion);
    map['payload_sha256'] = Variable<String>(payloadSha256);
    map['content_sha256'] = Variable<String>(contentSha256);
    map['goal_id'] = Variable<String>(goalId);
    map['imported_at'] = Variable<int>(importedAt);
    map['node_count'] = Variable<int>(nodeCount);
    map['mission_count'] = Variable<int>(missionCount);
    return map;
  }

  ImportReceiptsCompanion toCompanion(bool nullToAbsent) {
    return ImportReceiptsCompanion(
      schemaName: Value(schemaName),
      packageId: Value(packageId),
      schemaVersion: Value(schemaVersion),
      payloadSha256: Value(payloadSha256),
      contentSha256: Value(contentSha256),
      goalId: Value(goalId),
      importedAt: Value(importedAt),
      nodeCount: Value(nodeCount),
      missionCount: Value(missionCount),
    );
  }

  factory ImportReceipt.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ImportReceipt(
      schemaName: serializer.fromJson<String>(json['schemaName']),
      packageId: serializer.fromJson<String>(json['packageId']),
      schemaVersion: serializer.fromJson<int>(json['schemaVersion']),
      payloadSha256: serializer.fromJson<String>(json['payloadSha256']),
      contentSha256: serializer.fromJson<String>(json['contentSha256']),
      goalId: serializer.fromJson<String>(json['goalId']),
      importedAt: serializer.fromJson<int>(json['importedAt']),
      nodeCount: serializer.fromJson<int>(json['nodeCount']),
      missionCount: serializer.fromJson<int>(json['missionCount']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'schemaName': serializer.toJson<String>(schemaName),
      'packageId': serializer.toJson<String>(packageId),
      'schemaVersion': serializer.toJson<int>(schemaVersion),
      'payloadSha256': serializer.toJson<String>(payloadSha256),
      'contentSha256': serializer.toJson<String>(contentSha256),
      'goalId': serializer.toJson<String>(goalId),
      'importedAt': serializer.toJson<int>(importedAt),
      'nodeCount': serializer.toJson<int>(nodeCount),
      'missionCount': serializer.toJson<int>(missionCount),
    };
  }

  ImportReceipt copyWith({
    String? schemaName,
    String? packageId,
    int? schemaVersion,
    String? payloadSha256,
    String? contentSha256,
    String? goalId,
    int? importedAt,
    int? nodeCount,
    int? missionCount,
  }) => ImportReceipt(
    schemaName: schemaName ?? this.schemaName,
    packageId: packageId ?? this.packageId,
    schemaVersion: schemaVersion ?? this.schemaVersion,
    payloadSha256: payloadSha256 ?? this.payloadSha256,
    contentSha256: contentSha256 ?? this.contentSha256,
    goalId: goalId ?? this.goalId,
    importedAt: importedAt ?? this.importedAt,
    nodeCount: nodeCount ?? this.nodeCount,
    missionCount: missionCount ?? this.missionCount,
  );
  ImportReceipt copyWithCompanion(ImportReceiptsCompanion data) {
    return ImportReceipt(
      schemaName: data.schemaName.present
          ? data.schemaName.value
          : this.schemaName,
      packageId: data.packageId.present ? data.packageId.value : this.packageId,
      schemaVersion: data.schemaVersion.present
          ? data.schemaVersion.value
          : this.schemaVersion,
      payloadSha256: data.payloadSha256.present
          ? data.payloadSha256.value
          : this.payloadSha256,
      contentSha256: data.contentSha256.present
          ? data.contentSha256.value
          : this.contentSha256,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      importedAt: data.importedAt.present
          ? data.importedAt.value
          : this.importedAt,
      nodeCount: data.nodeCount.present ? data.nodeCount.value : this.nodeCount,
      missionCount: data.missionCount.present
          ? data.missionCount.value
          : this.missionCount,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ImportReceipt(')
          ..write('schemaName: $schemaName, ')
          ..write('packageId: $packageId, ')
          ..write('schemaVersion: $schemaVersion, ')
          ..write('payloadSha256: $payloadSha256, ')
          ..write('contentSha256: $contentSha256, ')
          ..write('goalId: $goalId, ')
          ..write('importedAt: $importedAt, ')
          ..write('nodeCount: $nodeCount, ')
          ..write('missionCount: $missionCount')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    schemaName,
    packageId,
    schemaVersion,
    payloadSha256,
    contentSha256,
    goalId,
    importedAt,
    nodeCount,
    missionCount,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ImportReceipt &&
          other.schemaName == this.schemaName &&
          other.packageId == this.packageId &&
          other.schemaVersion == this.schemaVersion &&
          other.payloadSha256 == this.payloadSha256 &&
          other.contentSha256 == this.contentSha256 &&
          other.goalId == this.goalId &&
          other.importedAt == this.importedAt &&
          other.nodeCount == this.nodeCount &&
          other.missionCount == this.missionCount);
}

class ImportReceiptsCompanion extends UpdateCompanion<ImportReceipt> {
  final Value<String> schemaName;
  final Value<String> packageId;
  final Value<int> schemaVersion;
  final Value<String> payloadSha256;
  final Value<String> contentSha256;
  final Value<String> goalId;
  final Value<int> importedAt;
  final Value<int> nodeCount;
  final Value<int> missionCount;
  final Value<int> rowid;
  const ImportReceiptsCompanion({
    this.schemaName = const Value.absent(),
    this.packageId = const Value.absent(),
    this.schemaVersion = const Value.absent(),
    this.payloadSha256 = const Value.absent(),
    this.contentSha256 = const Value.absent(),
    this.goalId = const Value.absent(),
    this.importedAt = const Value.absent(),
    this.nodeCount = const Value.absent(),
    this.missionCount = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ImportReceiptsCompanion.insert({
    required String schemaName,
    required String packageId,
    required int schemaVersion,
    required String payloadSha256,
    required String contentSha256,
    required String goalId,
    required int importedAt,
    required int nodeCount,
    required int missionCount,
    this.rowid = const Value.absent(),
  }) : schemaName = Value(schemaName),
       packageId = Value(packageId),
       schemaVersion = Value(schemaVersion),
       payloadSha256 = Value(payloadSha256),
       contentSha256 = Value(contentSha256),
       goalId = Value(goalId),
       importedAt = Value(importedAt),
       nodeCount = Value(nodeCount),
       missionCount = Value(missionCount);
  static Insertable<ImportReceipt> custom({
    Expression<String>? schemaName,
    Expression<String>? packageId,
    Expression<int>? schemaVersion,
    Expression<String>? payloadSha256,
    Expression<String>? contentSha256,
    Expression<String>? goalId,
    Expression<int>? importedAt,
    Expression<int>? nodeCount,
    Expression<int>? missionCount,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (schemaName != null) 'schema_name': schemaName,
      if (packageId != null) 'package_id': packageId,
      if (schemaVersion != null) 'schema_version': schemaVersion,
      if (payloadSha256 != null) 'payload_sha256': payloadSha256,
      if (contentSha256 != null) 'content_sha256': contentSha256,
      if (goalId != null) 'goal_id': goalId,
      if (importedAt != null) 'imported_at': importedAt,
      if (nodeCount != null) 'node_count': nodeCount,
      if (missionCount != null) 'mission_count': missionCount,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ImportReceiptsCompanion copyWith({
    Value<String>? schemaName,
    Value<String>? packageId,
    Value<int>? schemaVersion,
    Value<String>? payloadSha256,
    Value<String>? contentSha256,
    Value<String>? goalId,
    Value<int>? importedAt,
    Value<int>? nodeCount,
    Value<int>? missionCount,
    Value<int>? rowid,
  }) {
    return ImportReceiptsCompanion(
      schemaName: schemaName ?? this.schemaName,
      packageId: packageId ?? this.packageId,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      payloadSha256: payloadSha256 ?? this.payloadSha256,
      contentSha256: contentSha256 ?? this.contentSha256,
      goalId: goalId ?? this.goalId,
      importedAt: importedAt ?? this.importedAt,
      nodeCount: nodeCount ?? this.nodeCount,
      missionCount: missionCount ?? this.missionCount,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (schemaName.present) {
      map['schema_name'] = Variable<String>(schemaName.value);
    }
    if (packageId.present) {
      map['package_id'] = Variable<String>(packageId.value);
    }
    if (schemaVersion.present) {
      map['schema_version'] = Variable<int>(schemaVersion.value);
    }
    if (payloadSha256.present) {
      map['payload_sha256'] = Variable<String>(payloadSha256.value);
    }
    if (contentSha256.present) {
      map['content_sha256'] = Variable<String>(contentSha256.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (importedAt.present) {
      map['imported_at'] = Variable<int>(importedAt.value);
    }
    if (nodeCount.present) {
      map['node_count'] = Variable<int>(nodeCount.value);
    }
    if (missionCount.present) {
      map['mission_count'] = Variable<int>(missionCount.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ImportReceiptsCompanion(')
          ..write('schemaName: $schemaName, ')
          ..write('packageId: $packageId, ')
          ..write('schemaVersion: $schemaVersion, ')
          ..write('payloadSha256: $payloadSha256, ')
          ..write('contentSha256: $contentSha256, ')
          ..write('goalId: $goalId, ')
          ..write('importedAt: $importedAt, ')
          ..write('nodeCount: $nodeCount, ')
          ..write('missionCount: $missionCount, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MissionScheduleRevisionsTable extends MissionScheduleRevisions
    with TableInfo<$MissionScheduleRevisionsTable, MissionScheduleRevisionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MissionScheduleRevisionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _revisionNumberMeta = const VerificationMeta(
    'revisionNumber',
  );
  @override
  late final GeneratedColumn<int> revisionNumber = GeneratedColumn<int>(
    'revision_number',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scheduledDateMeta = const VerificationMeta(
    'scheduledDate',
  );
  @override
  late final GeneratedColumn<String> scheduledDate = GeneratedColumn<String>(
    'scheduled_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timeZoneMeta = const VerificationMeta(
    'timeZone',
  );
  @override
  late final GeneratedColumn<String> timeZone = GeneratedColumn<String>(
    'time_zone',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timePolicyMeta = const VerificationMeta(
    'timePolicy',
  );
  @override
  late final GeneratedColumn<String> timePolicy = GeneratedColumn<String>(
    'time_policy',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('FLEXIBLE'),
  );
  static const VerificationMeta _fixedStartAtMeta = const VerificationMeta(
    'fixedStartAt',
  );
  @override
  late final GeneratedColumn<int> fixedStartAt = GeneratedColumn<int>(
    'fixed_start_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _plannedDurationMinutesMeta =
      const VerificationMeta('plannedDurationMinutes');
  @override
  late final GeneratedColumn<int> plannedDurationMinutes = GeneratedColumn<int>(
    'planned_duration_minutes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _evidenceDeadlineAtMeta =
      const VerificationMeta('evidenceDeadlineAt');
  @override
  late final GeneratedColumn<int> evidenceDeadlineAt = GeneratedColumn<int>(
    'evidence_deadline_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _changeReasonMeta = const VerificationMeta(
    'changeReason',
  );
  @override
  late final GeneratedColumn<String> changeReason = GeneratedColumn<String>(
    'change_reason',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _changedAtMeta = const VerificationMeta(
    'changedAt',
  );
  @override
  late final GeneratedColumn<int> changedAt = GeneratedColumn<int>(
    'changed_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    missionId,
    revisionNumber,
    scheduledDate,
    timeZone,
    timePolicy,
    fixedStartAt,
    plannedDurationMinutes,
    evidenceDeadlineAt,
    changeReason,
    changedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'mission_schedule_revisions';
  @override
  VerificationContext validateIntegrity(
    Insertable<MissionScheduleRevisionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_missionIdMeta);
    }
    if (data.containsKey('revision_number')) {
      context.handle(
        _revisionNumberMeta,
        revisionNumber.isAcceptableOrUnknown(
          data['revision_number']!,
          _revisionNumberMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_revisionNumberMeta);
    }
    if (data.containsKey('scheduled_date')) {
      context.handle(
        _scheduledDateMeta,
        scheduledDate.isAcceptableOrUnknown(
          data['scheduled_date']!,
          _scheduledDateMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_scheduledDateMeta);
    }
    if (data.containsKey('time_zone')) {
      context.handle(
        _timeZoneMeta,
        timeZone.isAcceptableOrUnknown(data['time_zone']!, _timeZoneMeta),
      );
    } else if (isInserting) {
      context.missing(_timeZoneMeta);
    }
    if (data.containsKey('time_policy')) {
      context.handle(
        _timePolicyMeta,
        timePolicy.isAcceptableOrUnknown(data['time_policy']!, _timePolicyMeta),
      );
    }
    if (data.containsKey('fixed_start_at')) {
      context.handle(
        _fixedStartAtMeta,
        fixedStartAt.isAcceptableOrUnknown(
          data['fixed_start_at']!,
          _fixedStartAtMeta,
        ),
      );
    }
    if (data.containsKey('planned_duration_minutes')) {
      context.handle(
        _plannedDurationMinutesMeta,
        plannedDurationMinutes.isAcceptableOrUnknown(
          data['planned_duration_minutes']!,
          _plannedDurationMinutesMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_plannedDurationMinutesMeta);
    }
    if (data.containsKey('evidence_deadline_at')) {
      context.handle(
        _evidenceDeadlineAtMeta,
        evidenceDeadlineAt.isAcceptableOrUnknown(
          data['evidence_deadline_at']!,
          _evidenceDeadlineAtMeta,
        ),
      );
    }
    if (data.containsKey('change_reason')) {
      context.handle(
        _changeReasonMeta,
        changeReason.isAcceptableOrUnknown(
          data['change_reason']!,
          _changeReasonMeta,
        ),
      );
    }
    if (data.containsKey('changed_at')) {
      context.handle(
        _changedAtMeta,
        changedAt.isAcceptableOrUnknown(data['changed_at']!, _changedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_changedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {missionId, revisionNumber},
  ];
  @override
  MissionScheduleRevisionRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MissionScheduleRevisionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      )!,
      revisionNumber: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision_number'],
      )!,
      scheduledDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scheduled_date'],
      )!,
      timeZone: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}time_zone'],
      )!,
      timePolicy: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}time_policy'],
      )!,
      fixedStartAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}fixed_start_at'],
      ),
      plannedDurationMinutes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}planned_duration_minutes'],
      )!,
      evidenceDeadlineAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}evidence_deadline_at'],
      ),
      changeReason: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}change_reason'],
      ),
      changedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}changed_at'],
      )!,
    );
  }

  @override
  $MissionScheduleRevisionsTable createAlias(String alias) {
    return $MissionScheduleRevisionsTable(attachedDatabase, alias);
  }
}

class MissionScheduleRevisionRow extends DataClass
    implements Insertable<MissionScheduleRevisionRow> {
  final String id;
  final String missionId;
  final int revisionNumber;
  final String scheduledDate;
  final String timeZone;
  final String timePolicy;
  final int? fixedStartAt;
  final int plannedDurationMinutes;
  final int? evidenceDeadlineAt;
  final String? changeReason;
  final int changedAt;
  const MissionScheduleRevisionRow({
    required this.id,
    required this.missionId,
    required this.revisionNumber,
    required this.scheduledDate,
    required this.timeZone,
    required this.timePolicy,
    this.fixedStartAt,
    required this.plannedDurationMinutes,
    this.evidenceDeadlineAt,
    this.changeReason,
    required this.changedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['mission_id'] = Variable<String>(missionId);
    map['revision_number'] = Variable<int>(revisionNumber);
    map['scheduled_date'] = Variable<String>(scheduledDate);
    map['time_zone'] = Variable<String>(timeZone);
    map['time_policy'] = Variable<String>(timePolicy);
    if (!nullToAbsent || fixedStartAt != null) {
      map['fixed_start_at'] = Variable<int>(fixedStartAt);
    }
    map['planned_duration_minutes'] = Variable<int>(plannedDurationMinutes);
    if (!nullToAbsent || evidenceDeadlineAt != null) {
      map['evidence_deadline_at'] = Variable<int>(evidenceDeadlineAt);
    }
    if (!nullToAbsent || changeReason != null) {
      map['change_reason'] = Variable<String>(changeReason);
    }
    map['changed_at'] = Variable<int>(changedAt);
    return map;
  }

  MissionScheduleRevisionsCompanion toCompanion(bool nullToAbsent) {
    return MissionScheduleRevisionsCompanion(
      id: Value(id),
      missionId: Value(missionId),
      revisionNumber: Value(revisionNumber),
      scheduledDate: Value(scheduledDate),
      timeZone: Value(timeZone),
      timePolicy: Value(timePolicy),
      fixedStartAt: fixedStartAt == null && nullToAbsent
          ? const Value.absent()
          : Value(fixedStartAt),
      plannedDurationMinutes: Value(plannedDurationMinutes),
      evidenceDeadlineAt: evidenceDeadlineAt == null && nullToAbsent
          ? const Value.absent()
          : Value(evidenceDeadlineAt),
      changeReason: changeReason == null && nullToAbsent
          ? const Value.absent()
          : Value(changeReason),
      changedAt: Value(changedAt),
    );
  }

  factory MissionScheduleRevisionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MissionScheduleRevisionRow(
      id: serializer.fromJson<String>(json['id']),
      missionId: serializer.fromJson<String>(json['missionId']),
      revisionNumber: serializer.fromJson<int>(json['revisionNumber']),
      scheduledDate: serializer.fromJson<String>(json['scheduledDate']),
      timeZone: serializer.fromJson<String>(json['timeZone']),
      timePolicy: serializer.fromJson<String>(json['timePolicy']),
      fixedStartAt: serializer.fromJson<int?>(json['fixedStartAt']),
      plannedDurationMinutes: serializer.fromJson<int>(
        json['plannedDurationMinutes'],
      ),
      evidenceDeadlineAt: serializer.fromJson<int?>(json['evidenceDeadlineAt']),
      changeReason: serializer.fromJson<String?>(json['changeReason']),
      changedAt: serializer.fromJson<int>(json['changedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'missionId': serializer.toJson<String>(missionId),
      'revisionNumber': serializer.toJson<int>(revisionNumber),
      'scheduledDate': serializer.toJson<String>(scheduledDate),
      'timeZone': serializer.toJson<String>(timeZone),
      'timePolicy': serializer.toJson<String>(timePolicy),
      'fixedStartAt': serializer.toJson<int?>(fixedStartAt),
      'plannedDurationMinutes': serializer.toJson<int>(plannedDurationMinutes),
      'evidenceDeadlineAt': serializer.toJson<int?>(evidenceDeadlineAt),
      'changeReason': serializer.toJson<String?>(changeReason),
      'changedAt': serializer.toJson<int>(changedAt),
    };
  }

  MissionScheduleRevisionRow copyWith({
    String? id,
    String? missionId,
    int? revisionNumber,
    String? scheduledDate,
    String? timeZone,
    String? timePolicy,
    Value<int?> fixedStartAt = const Value.absent(),
    int? plannedDurationMinutes,
    Value<int?> evidenceDeadlineAt = const Value.absent(),
    Value<String?> changeReason = const Value.absent(),
    int? changedAt,
  }) => MissionScheduleRevisionRow(
    id: id ?? this.id,
    missionId: missionId ?? this.missionId,
    revisionNumber: revisionNumber ?? this.revisionNumber,
    scheduledDate: scheduledDate ?? this.scheduledDate,
    timeZone: timeZone ?? this.timeZone,
    timePolicy: timePolicy ?? this.timePolicy,
    fixedStartAt: fixedStartAt.present ? fixedStartAt.value : this.fixedStartAt,
    plannedDurationMinutes:
        plannedDurationMinutes ?? this.plannedDurationMinutes,
    evidenceDeadlineAt: evidenceDeadlineAt.present
        ? evidenceDeadlineAt.value
        : this.evidenceDeadlineAt,
    changeReason: changeReason.present ? changeReason.value : this.changeReason,
    changedAt: changedAt ?? this.changedAt,
  );
  MissionScheduleRevisionRow copyWithCompanion(
    MissionScheduleRevisionsCompanion data,
  ) {
    return MissionScheduleRevisionRow(
      id: data.id.present ? data.id.value : this.id,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      revisionNumber: data.revisionNumber.present
          ? data.revisionNumber.value
          : this.revisionNumber,
      scheduledDate: data.scheduledDate.present
          ? data.scheduledDate.value
          : this.scheduledDate,
      timeZone: data.timeZone.present ? data.timeZone.value : this.timeZone,
      timePolicy: data.timePolicy.present
          ? data.timePolicy.value
          : this.timePolicy,
      fixedStartAt: data.fixedStartAt.present
          ? data.fixedStartAt.value
          : this.fixedStartAt,
      plannedDurationMinutes: data.plannedDurationMinutes.present
          ? data.plannedDurationMinutes.value
          : this.plannedDurationMinutes,
      evidenceDeadlineAt: data.evidenceDeadlineAt.present
          ? data.evidenceDeadlineAt.value
          : this.evidenceDeadlineAt,
      changeReason: data.changeReason.present
          ? data.changeReason.value
          : this.changeReason,
      changedAt: data.changedAt.present ? data.changedAt.value : this.changedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MissionScheduleRevisionRow(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('revisionNumber: $revisionNumber, ')
          ..write('scheduledDate: $scheduledDate, ')
          ..write('timeZone: $timeZone, ')
          ..write('timePolicy: $timePolicy, ')
          ..write('fixedStartAt: $fixedStartAt, ')
          ..write('plannedDurationMinutes: $plannedDurationMinutes, ')
          ..write('evidenceDeadlineAt: $evidenceDeadlineAt, ')
          ..write('changeReason: $changeReason, ')
          ..write('changedAt: $changedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    missionId,
    revisionNumber,
    scheduledDate,
    timeZone,
    timePolicy,
    fixedStartAt,
    plannedDurationMinutes,
    evidenceDeadlineAt,
    changeReason,
    changedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MissionScheduleRevisionRow &&
          other.id == this.id &&
          other.missionId == this.missionId &&
          other.revisionNumber == this.revisionNumber &&
          other.scheduledDate == this.scheduledDate &&
          other.timeZone == this.timeZone &&
          other.timePolicy == this.timePolicy &&
          other.fixedStartAt == this.fixedStartAt &&
          other.plannedDurationMinutes == this.plannedDurationMinutes &&
          other.evidenceDeadlineAt == this.evidenceDeadlineAt &&
          other.changeReason == this.changeReason &&
          other.changedAt == this.changedAt);
}

class MissionScheduleRevisionsCompanion
    extends UpdateCompanion<MissionScheduleRevisionRow> {
  final Value<String> id;
  final Value<String> missionId;
  final Value<int> revisionNumber;
  final Value<String> scheduledDate;
  final Value<String> timeZone;
  final Value<String> timePolicy;
  final Value<int?> fixedStartAt;
  final Value<int> plannedDurationMinutes;
  final Value<int?> evidenceDeadlineAt;
  final Value<String?> changeReason;
  final Value<int> changedAt;
  final Value<int> rowid;
  const MissionScheduleRevisionsCompanion({
    this.id = const Value.absent(),
    this.missionId = const Value.absent(),
    this.revisionNumber = const Value.absent(),
    this.scheduledDate = const Value.absent(),
    this.timeZone = const Value.absent(),
    this.timePolicy = const Value.absent(),
    this.fixedStartAt = const Value.absent(),
    this.plannedDurationMinutes = const Value.absent(),
    this.evidenceDeadlineAt = const Value.absent(),
    this.changeReason = const Value.absent(),
    this.changedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MissionScheduleRevisionsCompanion.insert({
    required String id,
    required String missionId,
    required int revisionNumber,
    required String scheduledDate,
    required String timeZone,
    this.timePolicy = const Value.absent(),
    this.fixedStartAt = const Value.absent(),
    required int plannedDurationMinutes,
    this.evidenceDeadlineAt = const Value.absent(),
    this.changeReason = const Value.absent(),
    required int changedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       missionId = Value(missionId),
       revisionNumber = Value(revisionNumber),
       scheduledDate = Value(scheduledDate),
       timeZone = Value(timeZone),
       plannedDurationMinutes = Value(plannedDurationMinutes),
       changedAt = Value(changedAt);
  static Insertable<MissionScheduleRevisionRow> custom({
    Expression<String>? id,
    Expression<String>? missionId,
    Expression<int>? revisionNumber,
    Expression<String>? scheduledDate,
    Expression<String>? timeZone,
    Expression<String>? timePolicy,
    Expression<int>? fixedStartAt,
    Expression<int>? plannedDurationMinutes,
    Expression<int>? evidenceDeadlineAt,
    Expression<String>? changeReason,
    Expression<int>? changedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (missionId != null) 'mission_id': missionId,
      if (revisionNumber != null) 'revision_number': revisionNumber,
      if (scheduledDate != null) 'scheduled_date': scheduledDate,
      if (timeZone != null) 'time_zone': timeZone,
      if (timePolicy != null) 'time_policy': timePolicy,
      if (fixedStartAt != null) 'fixed_start_at': fixedStartAt,
      if (plannedDurationMinutes != null)
        'planned_duration_minutes': plannedDurationMinutes,
      if (evidenceDeadlineAt != null)
        'evidence_deadline_at': evidenceDeadlineAt,
      if (changeReason != null) 'change_reason': changeReason,
      if (changedAt != null) 'changed_at': changedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MissionScheduleRevisionsCompanion copyWith({
    Value<String>? id,
    Value<String>? missionId,
    Value<int>? revisionNumber,
    Value<String>? scheduledDate,
    Value<String>? timeZone,
    Value<String>? timePolicy,
    Value<int?>? fixedStartAt,
    Value<int>? plannedDurationMinutes,
    Value<int?>? evidenceDeadlineAt,
    Value<String?>? changeReason,
    Value<int>? changedAt,
    Value<int>? rowid,
  }) {
    return MissionScheduleRevisionsCompanion(
      id: id ?? this.id,
      missionId: missionId ?? this.missionId,
      revisionNumber: revisionNumber ?? this.revisionNumber,
      scheduledDate: scheduledDate ?? this.scheduledDate,
      timeZone: timeZone ?? this.timeZone,
      timePolicy: timePolicy ?? this.timePolicy,
      fixedStartAt: fixedStartAt ?? this.fixedStartAt,
      plannedDurationMinutes:
          plannedDurationMinutes ?? this.plannedDurationMinutes,
      evidenceDeadlineAt: evidenceDeadlineAt ?? this.evidenceDeadlineAt,
      changeReason: changeReason ?? this.changeReason,
      changedAt: changedAt ?? this.changedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (revisionNumber.present) {
      map['revision_number'] = Variable<int>(revisionNumber.value);
    }
    if (scheduledDate.present) {
      map['scheduled_date'] = Variable<String>(scheduledDate.value);
    }
    if (timeZone.present) {
      map['time_zone'] = Variable<String>(timeZone.value);
    }
    if (timePolicy.present) {
      map['time_policy'] = Variable<String>(timePolicy.value);
    }
    if (fixedStartAt.present) {
      map['fixed_start_at'] = Variable<int>(fixedStartAt.value);
    }
    if (plannedDurationMinutes.present) {
      map['planned_duration_minutes'] = Variable<int>(
        plannedDurationMinutes.value,
      );
    }
    if (evidenceDeadlineAt.present) {
      map['evidence_deadline_at'] = Variable<int>(evidenceDeadlineAt.value);
    }
    if (changeReason.present) {
      map['change_reason'] = Variable<String>(changeReason.value);
    }
    if (changedAt.present) {
      map['changed_at'] = Variable<int>(changedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MissionScheduleRevisionsCompanion(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('revisionNumber: $revisionNumber, ')
          ..write('scheduledDate: $scheduledDate, ')
          ..write('timeZone: $timeZone, ')
          ..write('timePolicy: $timePolicy, ')
          ..write('fixedStartAt: $fixedStartAt, ')
          ..write('plannedDurationMinutes: $plannedDurationMinutes, ')
          ..write('evidenceDeadlineAt: $evidenceDeadlineAt, ')
          ..write('changeReason: $changeReason, ')
          ..write('changedAt: $changedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ExecutionPlansTable extends ExecutionPlans
    with TableInfo<$ExecutionPlansTable, ExecutionPlanRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExecutionPlansTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'UNIQUE REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _objectiveMeta = const VerificationMeta(
    'objective',
  );
  @override
  late final GeneratedColumn<String> objective = GeneratedColumn<String>(
    'objective',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stepsMeta = const VerificationMeta('steps');
  @override
  late final GeneratedColumn<String> steps = GeneratedColumn<String>(
    'steps',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _verificationCriteriaMeta =
      const VerificationMeta('verificationCriteria');
  @override
  late final GeneratedColumn<String> verificationCriteria =
      GeneratedColumn<String>(
        'verification_criteria',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    missionId,
    objective,
    steps,
    verificationCriteria,
    notes,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'execution_plans';
  @override
  VerificationContext validateIntegrity(
    Insertable<ExecutionPlanRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_missionIdMeta);
    }
    if (data.containsKey('objective')) {
      context.handle(
        _objectiveMeta,
        objective.isAcceptableOrUnknown(data['objective']!, _objectiveMeta),
      );
    } else if (isInserting) {
      context.missing(_objectiveMeta);
    }
    if (data.containsKey('steps')) {
      context.handle(
        _stepsMeta,
        steps.isAcceptableOrUnknown(data['steps']!, _stepsMeta),
      );
    }
    if (data.containsKey('verification_criteria')) {
      context.handle(
        _verificationCriteriaMeta,
        verificationCriteria.isAcceptableOrUnknown(
          data['verification_criteria']!,
          _verificationCriteriaMeta,
        ),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ExecutionPlanRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ExecutionPlanRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      )!,
      objective: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}objective'],
      )!,
      steps: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}steps'],
      )!,
      verificationCriteria: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}verification_criteria'],
      ),
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ExecutionPlansTable createAlias(String alias) {
    return $ExecutionPlansTable(attachedDatabase, alias);
  }
}

class ExecutionPlanRow extends DataClass
    implements Insertable<ExecutionPlanRow> {
  final String id;
  final String missionId;
  final String objective;
  final String steps;
  final String? verificationCriteria;
  final String? notes;
  final int createdAt;
  final int updatedAt;
  const ExecutionPlanRow({
    required this.id,
    required this.missionId,
    required this.objective,
    required this.steps,
    this.verificationCriteria,
    this.notes,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['mission_id'] = Variable<String>(missionId);
    map['objective'] = Variable<String>(objective);
    map['steps'] = Variable<String>(steps);
    if (!nullToAbsent || verificationCriteria != null) {
      map['verification_criteria'] = Variable<String>(verificationCriteria);
    }
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  ExecutionPlansCompanion toCompanion(bool nullToAbsent) {
    return ExecutionPlansCompanion(
      id: Value(id),
      missionId: Value(missionId),
      objective: Value(objective),
      steps: Value(steps),
      verificationCriteria: verificationCriteria == null && nullToAbsent
          ? const Value.absent()
          : Value(verificationCriteria),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory ExecutionPlanRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ExecutionPlanRow(
      id: serializer.fromJson<String>(json['id']),
      missionId: serializer.fromJson<String>(json['missionId']),
      objective: serializer.fromJson<String>(json['objective']),
      steps: serializer.fromJson<String>(json['steps']),
      verificationCriteria: serializer.fromJson<String?>(
        json['verificationCriteria'],
      ),
      notes: serializer.fromJson<String?>(json['notes']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'missionId': serializer.toJson<String>(missionId),
      'objective': serializer.toJson<String>(objective),
      'steps': serializer.toJson<String>(steps),
      'verificationCriteria': serializer.toJson<String?>(verificationCriteria),
      'notes': serializer.toJson<String?>(notes),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  ExecutionPlanRow copyWith({
    String? id,
    String? missionId,
    String? objective,
    String? steps,
    Value<String?> verificationCriteria = const Value.absent(),
    Value<String?> notes = const Value.absent(),
    int? createdAt,
    int? updatedAt,
  }) => ExecutionPlanRow(
    id: id ?? this.id,
    missionId: missionId ?? this.missionId,
    objective: objective ?? this.objective,
    steps: steps ?? this.steps,
    verificationCriteria: verificationCriteria.present
        ? verificationCriteria.value
        : this.verificationCriteria,
    notes: notes.present ? notes.value : this.notes,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ExecutionPlanRow copyWithCompanion(ExecutionPlansCompanion data) {
    return ExecutionPlanRow(
      id: data.id.present ? data.id.value : this.id,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      objective: data.objective.present ? data.objective.value : this.objective,
      steps: data.steps.present ? data.steps.value : this.steps,
      verificationCriteria: data.verificationCriteria.present
          ? data.verificationCriteria.value
          : this.verificationCriteria,
      notes: data.notes.present ? data.notes.value : this.notes,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ExecutionPlanRow(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('objective: $objective, ')
          ..write('steps: $steps, ')
          ..write('verificationCriteria: $verificationCriteria, ')
          ..write('notes: $notes, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    missionId,
    objective,
    steps,
    verificationCriteria,
    notes,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ExecutionPlanRow &&
          other.id == this.id &&
          other.missionId == this.missionId &&
          other.objective == this.objective &&
          other.steps == this.steps &&
          other.verificationCriteria == this.verificationCriteria &&
          other.notes == this.notes &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class ExecutionPlansCompanion extends UpdateCompanion<ExecutionPlanRow> {
  final Value<String> id;
  final Value<String> missionId;
  final Value<String> objective;
  final Value<String> steps;
  final Value<String?> verificationCriteria;
  final Value<String?> notes;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const ExecutionPlansCompanion({
    this.id = const Value.absent(),
    this.missionId = const Value.absent(),
    this.objective = const Value.absent(),
    this.steps = const Value.absent(),
    this.verificationCriteria = const Value.absent(),
    this.notes = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ExecutionPlansCompanion.insert({
    required String id,
    required String missionId,
    required String objective,
    this.steps = const Value.absent(),
    this.verificationCriteria = const Value.absent(),
    this.notes = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       missionId = Value(missionId),
       objective = Value(objective),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<ExecutionPlanRow> custom({
    Expression<String>? id,
    Expression<String>? missionId,
    Expression<String>? objective,
    Expression<String>? steps,
    Expression<String>? verificationCriteria,
    Expression<String>? notes,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (missionId != null) 'mission_id': missionId,
      if (objective != null) 'objective': objective,
      if (steps != null) 'steps': steps,
      if (verificationCriteria != null)
        'verification_criteria': verificationCriteria,
      if (notes != null) 'notes': notes,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ExecutionPlansCompanion copyWith({
    Value<String>? id,
    Value<String>? missionId,
    Value<String>? objective,
    Value<String>? steps,
    Value<String?>? verificationCriteria,
    Value<String?>? notes,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return ExecutionPlansCompanion(
      id: id ?? this.id,
      missionId: missionId ?? this.missionId,
      objective: objective ?? this.objective,
      steps: steps ?? this.steps,
      verificationCriteria: verificationCriteria ?? this.verificationCriteria,
      notes: notes ?? this.notes,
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
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (objective.present) {
      map['objective'] = Variable<String>(objective.value);
    }
    if (steps.present) {
      map['steps'] = Variable<String>(steps.value);
    }
    if (verificationCriteria.present) {
      map['verification_criteria'] = Variable<String>(
        verificationCriteria.value,
      );
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExecutionPlansCompanion(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('objective: $objective, ')
          ..write('steps: $steps, ')
          ..write('verificationCriteria: $verificationCriteria, ')
          ..write('notes: $notes, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ExecutionEventsTable extends ExecutionEvents
    with TableInfo<$ExecutionEventsTable, ExecutionEventRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ExecutionEventsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _sequenceMeta = const VerificationMeta(
    'sequence',
  );
  @override
  late final GeneratedColumn<int> sequence = GeneratedColumn<int>(
    'sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _occurredAtMeta = const VerificationMeta(
    'occurredAt',
  );
  @override
  late final GeneratedColumn<int> occurredAt = GeneratedColumn<int>(
    'occurred_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scheduleRevisionIdMeta =
      const VerificationMeta('scheduleRevisionId');
  @override
  late final GeneratedColumn<String> scheduleRevisionId =
      GeneratedColumn<String>(
        'schedule_revision_id',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultConstraints: GeneratedColumn.constraintIsAlways(
          'REFERENCES mission_schedule_revisions (id)',
        ),
      );
  static const VerificationMeta _grantedDurationMinutesMeta =
      const VerificationMeta('grantedDurationMinutes');
  @override
  late final GeneratedColumn<int> grantedDurationMinutes = GeneratedColumn<int>(
    'granted_duration_minutes',
    aliasedName,
    true,
    type: DriftSqlType.int,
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
  static const VerificationMeta _userReportedResultMeta =
      const VerificationMeta('userReportedResult');
  @override
  late final GeneratedColumn<String> userReportedResult =
      GeneratedColumn<String>(
        'user_reported_result',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _submitOptionalEvidenceMeta =
      const VerificationMeta('submitOptionalEvidence');
  @override
  late final GeneratedColumn<bool> submitOptionalEvidence =
      GeneratedColumn<bool>(
        'submit_optional_evidence',
        aliasedName,
        true,
        type: DriftSqlType.bool,
        requiredDuringInsert: false,
        defaultConstraints: GeneratedColumn.constraintIsAlways(
          'CHECK ("submit_optional_evidence" IN (0, 1))',
        ),
      );
  static const VerificationMeta _isRetrospectiveMeta = const VerificationMeta(
    'isRetrospective',
  );
  @override
  late final GeneratedColumn<bool> isRetrospective = GeneratedColumn<bool>(
    'is_retrospective',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("is_retrospective" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    missionId,
    sequence,
    type,
    occurredAt,
    scheduleRevisionId,
    grantedDurationMinutes,
    reason,
    userReportedResult,
    submitOptionalEvidence,
    isRetrospective,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'execution_events';
  @override
  VerificationContext validateIntegrity(
    Insertable<ExecutionEventRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_missionIdMeta);
    }
    if (data.containsKey('sequence')) {
      context.handle(
        _sequenceMeta,
        sequence.isAcceptableOrUnknown(data['sequence']!, _sequenceMeta),
      );
    } else if (isInserting) {
      context.missing(_sequenceMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('occurred_at')) {
      context.handle(
        _occurredAtMeta,
        occurredAt.isAcceptableOrUnknown(data['occurred_at']!, _occurredAtMeta),
      );
    } else if (isInserting) {
      context.missing(_occurredAtMeta);
    }
    if (data.containsKey('schedule_revision_id')) {
      context.handle(
        _scheduleRevisionIdMeta,
        scheduleRevisionId.isAcceptableOrUnknown(
          data['schedule_revision_id']!,
          _scheduleRevisionIdMeta,
        ),
      );
    }
    if (data.containsKey('granted_duration_minutes')) {
      context.handle(
        _grantedDurationMinutesMeta,
        grantedDurationMinutes.isAcceptableOrUnknown(
          data['granted_duration_minutes']!,
          _grantedDurationMinutesMeta,
        ),
      );
    }
    if (data.containsKey('reason')) {
      context.handle(
        _reasonMeta,
        reason.isAcceptableOrUnknown(data['reason']!, _reasonMeta),
      );
    }
    if (data.containsKey('user_reported_result')) {
      context.handle(
        _userReportedResultMeta,
        userReportedResult.isAcceptableOrUnknown(
          data['user_reported_result']!,
          _userReportedResultMeta,
        ),
      );
    }
    if (data.containsKey('submit_optional_evidence')) {
      context.handle(
        _submitOptionalEvidenceMeta,
        submitOptionalEvidence.isAcceptableOrUnknown(
          data['submit_optional_evidence']!,
          _submitOptionalEvidenceMeta,
        ),
      );
    }
    if (data.containsKey('is_retrospective')) {
      context.handle(
        _isRetrospectiveMeta,
        isRetrospective.isAcceptableOrUnknown(
          data['is_retrospective']!,
          _isRetrospectiveMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {missionId, sequence},
  ];
  @override
  ExecutionEventRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ExecutionEventRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      )!,
      sequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sequence'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      occurredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}occurred_at'],
      )!,
      scheduleRevisionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}schedule_revision_id'],
      ),
      grantedDurationMinutes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}granted_duration_minutes'],
      ),
      reason: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}reason'],
      ),
      userReportedResult: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_reported_result'],
      ),
      submitOptionalEvidence: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}submit_optional_evidence'],
      ),
      isRetrospective: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}is_retrospective'],
      )!,
    );
  }

  @override
  $ExecutionEventsTable createAlias(String alias) {
    return $ExecutionEventsTable(attachedDatabase, alias);
  }
}

class ExecutionEventRow extends DataClass
    implements Insertable<ExecutionEventRow> {
  final String id;
  final String missionId;
  final int sequence;
  final String type;
  final int occurredAt;
  final String? scheduleRevisionId;
  final int? grantedDurationMinutes;
  final String? reason;
  final String? userReportedResult;
  final bool? submitOptionalEvidence;
  final bool isRetrospective;
  const ExecutionEventRow({
    required this.id,
    required this.missionId,
    required this.sequence,
    required this.type,
    required this.occurredAt,
    this.scheduleRevisionId,
    this.grantedDurationMinutes,
    this.reason,
    this.userReportedResult,
    this.submitOptionalEvidence,
    required this.isRetrospective,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['mission_id'] = Variable<String>(missionId);
    map['sequence'] = Variable<int>(sequence);
    map['type'] = Variable<String>(type);
    map['occurred_at'] = Variable<int>(occurredAt);
    if (!nullToAbsent || scheduleRevisionId != null) {
      map['schedule_revision_id'] = Variable<String>(scheduleRevisionId);
    }
    if (!nullToAbsent || grantedDurationMinutes != null) {
      map['granted_duration_minutes'] = Variable<int>(grantedDurationMinutes);
    }
    if (!nullToAbsent || reason != null) {
      map['reason'] = Variable<String>(reason);
    }
    if (!nullToAbsent || userReportedResult != null) {
      map['user_reported_result'] = Variable<String>(userReportedResult);
    }
    if (!nullToAbsent || submitOptionalEvidence != null) {
      map['submit_optional_evidence'] = Variable<bool>(submitOptionalEvidence);
    }
    map['is_retrospective'] = Variable<bool>(isRetrospective);
    return map;
  }

  ExecutionEventsCompanion toCompanion(bool nullToAbsent) {
    return ExecutionEventsCompanion(
      id: Value(id),
      missionId: Value(missionId),
      sequence: Value(sequence),
      type: Value(type),
      occurredAt: Value(occurredAt),
      scheduleRevisionId: scheduleRevisionId == null && nullToAbsent
          ? const Value.absent()
          : Value(scheduleRevisionId),
      grantedDurationMinutes: grantedDurationMinutes == null && nullToAbsent
          ? const Value.absent()
          : Value(grantedDurationMinutes),
      reason: reason == null && nullToAbsent
          ? const Value.absent()
          : Value(reason),
      userReportedResult: userReportedResult == null && nullToAbsent
          ? const Value.absent()
          : Value(userReportedResult),
      submitOptionalEvidence: submitOptionalEvidence == null && nullToAbsent
          ? const Value.absent()
          : Value(submitOptionalEvidence),
      isRetrospective: Value(isRetrospective),
    );
  }

  factory ExecutionEventRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ExecutionEventRow(
      id: serializer.fromJson<String>(json['id']),
      missionId: serializer.fromJson<String>(json['missionId']),
      sequence: serializer.fromJson<int>(json['sequence']),
      type: serializer.fromJson<String>(json['type']),
      occurredAt: serializer.fromJson<int>(json['occurredAt']),
      scheduleRevisionId: serializer.fromJson<String?>(
        json['scheduleRevisionId'],
      ),
      grantedDurationMinutes: serializer.fromJson<int?>(
        json['grantedDurationMinutes'],
      ),
      reason: serializer.fromJson<String?>(json['reason']),
      userReportedResult: serializer.fromJson<String?>(
        json['userReportedResult'],
      ),
      submitOptionalEvidence: serializer.fromJson<bool?>(
        json['submitOptionalEvidence'],
      ),
      isRetrospective: serializer.fromJson<bool>(json['isRetrospective']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'missionId': serializer.toJson<String>(missionId),
      'sequence': serializer.toJson<int>(sequence),
      'type': serializer.toJson<String>(type),
      'occurredAt': serializer.toJson<int>(occurredAt),
      'scheduleRevisionId': serializer.toJson<String?>(scheduleRevisionId),
      'grantedDurationMinutes': serializer.toJson<int?>(grantedDurationMinutes),
      'reason': serializer.toJson<String?>(reason),
      'userReportedResult': serializer.toJson<String?>(userReportedResult),
      'submitOptionalEvidence': serializer.toJson<bool?>(
        submitOptionalEvidence,
      ),
      'isRetrospective': serializer.toJson<bool>(isRetrospective),
    };
  }

  ExecutionEventRow copyWith({
    String? id,
    String? missionId,
    int? sequence,
    String? type,
    int? occurredAt,
    Value<String?> scheduleRevisionId = const Value.absent(),
    Value<int?> grantedDurationMinutes = const Value.absent(),
    Value<String?> reason = const Value.absent(),
    Value<String?> userReportedResult = const Value.absent(),
    Value<bool?> submitOptionalEvidence = const Value.absent(),
    bool? isRetrospective,
  }) => ExecutionEventRow(
    id: id ?? this.id,
    missionId: missionId ?? this.missionId,
    sequence: sequence ?? this.sequence,
    type: type ?? this.type,
    occurredAt: occurredAt ?? this.occurredAt,
    scheduleRevisionId: scheduleRevisionId.present
        ? scheduleRevisionId.value
        : this.scheduleRevisionId,
    grantedDurationMinutes: grantedDurationMinutes.present
        ? grantedDurationMinutes.value
        : this.grantedDurationMinutes,
    reason: reason.present ? reason.value : this.reason,
    userReportedResult: userReportedResult.present
        ? userReportedResult.value
        : this.userReportedResult,
    submitOptionalEvidence: submitOptionalEvidence.present
        ? submitOptionalEvidence.value
        : this.submitOptionalEvidence,
    isRetrospective: isRetrospective ?? this.isRetrospective,
  );
  ExecutionEventRow copyWithCompanion(ExecutionEventsCompanion data) {
    return ExecutionEventRow(
      id: data.id.present ? data.id.value : this.id,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      sequence: data.sequence.present ? data.sequence.value : this.sequence,
      type: data.type.present ? data.type.value : this.type,
      occurredAt: data.occurredAt.present
          ? data.occurredAt.value
          : this.occurredAt,
      scheduleRevisionId: data.scheduleRevisionId.present
          ? data.scheduleRevisionId.value
          : this.scheduleRevisionId,
      grantedDurationMinutes: data.grantedDurationMinutes.present
          ? data.grantedDurationMinutes.value
          : this.grantedDurationMinutes,
      reason: data.reason.present ? data.reason.value : this.reason,
      userReportedResult: data.userReportedResult.present
          ? data.userReportedResult.value
          : this.userReportedResult,
      submitOptionalEvidence: data.submitOptionalEvidence.present
          ? data.submitOptionalEvidence.value
          : this.submitOptionalEvidence,
      isRetrospective: data.isRetrospective.present
          ? data.isRetrospective.value
          : this.isRetrospective,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ExecutionEventRow(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('sequence: $sequence, ')
          ..write('type: $type, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('scheduleRevisionId: $scheduleRevisionId, ')
          ..write('grantedDurationMinutes: $grantedDurationMinutes, ')
          ..write('reason: $reason, ')
          ..write('userReportedResult: $userReportedResult, ')
          ..write('submitOptionalEvidence: $submitOptionalEvidence, ')
          ..write('isRetrospective: $isRetrospective')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    missionId,
    sequence,
    type,
    occurredAt,
    scheduleRevisionId,
    grantedDurationMinutes,
    reason,
    userReportedResult,
    submitOptionalEvidence,
    isRetrospective,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ExecutionEventRow &&
          other.id == this.id &&
          other.missionId == this.missionId &&
          other.sequence == this.sequence &&
          other.type == this.type &&
          other.occurredAt == this.occurredAt &&
          other.scheduleRevisionId == this.scheduleRevisionId &&
          other.grantedDurationMinutes == this.grantedDurationMinutes &&
          other.reason == this.reason &&
          other.userReportedResult == this.userReportedResult &&
          other.submitOptionalEvidence == this.submitOptionalEvidence &&
          other.isRetrospective == this.isRetrospective);
}

class ExecutionEventsCompanion extends UpdateCompanion<ExecutionEventRow> {
  final Value<String> id;
  final Value<String> missionId;
  final Value<int> sequence;
  final Value<String> type;
  final Value<int> occurredAt;
  final Value<String?> scheduleRevisionId;
  final Value<int?> grantedDurationMinutes;
  final Value<String?> reason;
  final Value<String?> userReportedResult;
  final Value<bool?> submitOptionalEvidence;
  final Value<bool> isRetrospective;
  final Value<int> rowid;
  const ExecutionEventsCompanion({
    this.id = const Value.absent(),
    this.missionId = const Value.absent(),
    this.sequence = const Value.absent(),
    this.type = const Value.absent(),
    this.occurredAt = const Value.absent(),
    this.scheduleRevisionId = const Value.absent(),
    this.grantedDurationMinutes = const Value.absent(),
    this.reason = const Value.absent(),
    this.userReportedResult = const Value.absent(),
    this.submitOptionalEvidence = const Value.absent(),
    this.isRetrospective = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ExecutionEventsCompanion.insert({
    required String id,
    required String missionId,
    required int sequence,
    required String type,
    required int occurredAt,
    this.scheduleRevisionId = const Value.absent(),
    this.grantedDurationMinutes = const Value.absent(),
    this.reason = const Value.absent(),
    this.userReportedResult = const Value.absent(),
    this.submitOptionalEvidence = const Value.absent(),
    this.isRetrospective = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       missionId = Value(missionId),
       sequence = Value(sequence),
       type = Value(type),
       occurredAt = Value(occurredAt);
  static Insertable<ExecutionEventRow> custom({
    Expression<String>? id,
    Expression<String>? missionId,
    Expression<int>? sequence,
    Expression<String>? type,
    Expression<int>? occurredAt,
    Expression<String>? scheduleRevisionId,
    Expression<int>? grantedDurationMinutes,
    Expression<String>? reason,
    Expression<String>? userReportedResult,
    Expression<bool>? submitOptionalEvidence,
    Expression<bool>? isRetrospective,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (missionId != null) 'mission_id': missionId,
      if (sequence != null) 'sequence': sequence,
      if (type != null) 'type': type,
      if (occurredAt != null) 'occurred_at': occurredAt,
      if (scheduleRevisionId != null)
        'schedule_revision_id': scheduleRevisionId,
      if (grantedDurationMinutes != null)
        'granted_duration_minutes': grantedDurationMinutes,
      if (reason != null) 'reason': reason,
      if (userReportedResult != null)
        'user_reported_result': userReportedResult,
      if (submitOptionalEvidence != null)
        'submit_optional_evidence': submitOptionalEvidence,
      if (isRetrospective != null) 'is_retrospective': isRetrospective,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ExecutionEventsCompanion copyWith({
    Value<String>? id,
    Value<String>? missionId,
    Value<int>? sequence,
    Value<String>? type,
    Value<int>? occurredAt,
    Value<String?>? scheduleRevisionId,
    Value<int?>? grantedDurationMinutes,
    Value<String?>? reason,
    Value<String?>? userReportedResult,
    Value<bool?>? submitOptionalEvidence,
    Value<bool>? isRetrospective,
    Value<int>? rowid,
  }) {
    return ExecutionEventsCompanion(
      id: id ?? this.id,
      missionId: missionId ?? this.missionId,
      sequence: sequence ?? this.sequence,
      type: type ?? this.type,
      occurredAt: occurredAt ?? this.occurredAt,
      scheduleRevisionId: scheduleRevisionId ?? this.scheduleRevisionId,
      grantedDurationMinutes:
          grantedDurationMinutes ?? this.grantedDurationMinutes,
      reason: reason ?? this.reason,
      userReportedResult: userReportedResult ?? this.userReportedResult,
      submitOptionalEvidence:
          submitOptionalEvidence ?? this.submitOptionalEvidence,
      isRetrospective: isRetrospective ?? this.isRetrospective,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (sequence.present) {
      map['sequence'] = Variable<int>(sequence.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (occurredAt.present) {
      map['occurred_at'] = Variable<int>(occurredAt.value);
    }
    if (scheduleRevisionId.present) {
      map['schedule_revision_id'] = Variable<String>(scheduleRevisionId.value);
    }
    if (grantedDurationMinutes.present) {
      map['granted_duration_minutes'] = Variable<int>(
        grantedDurationMinutes.value,
      );
    }
    if (reason.present) {
      map['reason'] = Variable<String>(reason.value);
    }
    if (userReportedResult.present) {
      map['user_reported_result'] = Variable<String>(userReportedResult.value);
    }
    if (submitOptionalEvidence.present) {
      map['submit_optional_evidence'] = Variable<bool>(
        submitOptionalEvidence.value,
      );
    }
    if (isRetrospective.present) {
      map['is_retrospective'] = Variable<bool>(isRetrospective.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ExecutionEventsCompanion(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('sequence: $sequence, ')
          ..write('type: $type, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('scheduleRevisionId: $scheduleRevisionId, ')
          ..write('grantedDurationMinutes: $grantedDurationMinutes, ')
          ..write('reason: $reason, ')
          ..write('userReportedResult: $userReportedResult, ')
          ..write('submitOptionalEvidence: $submitOptionalEvidence, ')
          ..write('isRetrospective: $isRetrospective, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $FailureRecordsTable extends FailureRecords
    with TableInfo<$FailureRecordsTable, FailureRecordRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $FailureRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _triggerMeta = const VerificationMeta(
    'trigger',
  );
  @override
  late final GeneratedColumn<String> trigger = GeneratedColumn<String>(
    'trigger',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _occurredAtMeta = const VerificationMeta(
    'occurredAt',
  );
  @override
  late final GeneratedColumn<int> occurredAt = GeneratedColumn<int>(
    'occurred_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _userReasonCategoryMeta =
      const VerificationMeta('userReasonCategory');
  @override
  late final GeneratedColumn<String> userReasonCategory =
      GeneratedColumn<String>(
        'user_reason_category',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _userReasonTextMeta = const VerificationMeta(
    'userReasonText',
  );
  @override
  late final GeneratedColumn<String> userReasonText = GeneratedColumn<String>(
    'user_reason_text',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    missionId,
    trigger,
    occurredAt,
    userReasonCategory,
    userReasonText,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'failure_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<FailureRecordRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_missionIdMeta);
    }
    if (data.containsKey('trigger')) {
      context.handle(
        _triggerMeta,
        trigger.isAcceptableOrUnknown(data['trigger']!, _triggerMeta),
      );
    } else if (isInserting) {
      context.missing(_triggerMeta);
    }
    if (data.containsKey('occurred_at')) {
      context.handle(
        _occurredAtMeta,
        occurredAt.isAcceptableOrUnknown(data['occurred_at']!, _occurredAtMeta),
      );
    } else if (isInserting) {
      context.missing(_occurredAtMeta);
    }
    if (data.containsKey('user_reason_category')) {
      context.handle(
        _userReasonCategoryMeta,
        userReasonCategory.isAcceptableOrUnknown(
          data['user_reason_category']!,
          _userReasonCategoryMeta,
        ),
      );
    }
    if (data.containsKey('user_reason_text')) {
      context.handle(
        _userReasonTextMeta,
        userReasonText.isAcceptableOrUnknown(
          data['user_reason_text']!,
          _userReasonTextMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {missionId, trigger},
  ];
  @override
  FailureRecordRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return FailureRecordRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      )!,
      trigger: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}trigger'],
      )!,
      occurredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}occurred_at'],
      )!,
      userReasonCategory: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_reason_category'],
      ),
      userReasonText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_reason_text'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $FailureRecordsTable createAlias(String alias) {
    return $FailureRecordsTable(attachedDatabase, alias);
  }
}

class FailureRecordRow extends DataClass
    implements Insertable<FailureRecordRow> {
  final String id;
  final String missionId;
  final String trigger;
  final int occurredAt;
  final String? userReasonCategory;
  final String? userReasonText;
  final int createdAt;
  const FailureRecordRow({
    required this.id,
    required this.missionId,
    required this.trigger,
    required this.occurredAt,
    this.userReasonCategory,
    this.userReasonText,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['mission_id'] = Variable<String>(missionId);
    map['trigger'] = Variable<String>(trigger);
    map['occurred_at'] = Variable<int>(occurredAt);
    if (!nullToAbsent || userReasonCategory != null) {
      map['user_reason_category'] = Variable<String>(userReasonCategory);
    }
    if (!nullToAbsent || userReasonText != null) {
      map['user_reason_text'] = Variable<String>(userReasonText);
    }
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  FailureRecordsCompanion toCompanion(bool nullToAbsent) {
    return FailureRecordsCompanion(
      id: Value(id),
      missionId: Value(missionId),
      trigger: Value(trigger),
      occurredAt: Value(occurredAt),
      userReasonCategory: userReasonCategory == null && nullToAbsent
          ? const Value.absent()
          : Value(userReasonCategory),
      userReasonText: userReasonText == null && nullToAbsent
          ? const Value.absent()
          : Value(userReasonText),
      createdAt: Value(createdAt),
    );
  }

  factory FailureRecordRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return FailureRecordRow(
      id: serializer.fromJson<String>(json['id']),
      missionId: serializer.fromJson<String>(json['missionId']),
      trigger: serializer.fromJson<String>(json['trigger']),
      occurredAt: serializer.fromJson<int>(json['occurredAt']),
      userReasonCategory: serializer.fromJson<String?>(
        json['userReasonCategory'],
      ),
      userReasonText: serializer.fromJson<String?>(json['userReasonText']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'missionId': serializer.toJson<String>(missionId),
      'trigger': serializer.toJson<String>(trigger),
      'occurredAt': serializer.toJson<int>(occurredAt),
      'userReasonCategory': serializer.toJson<String?>(userReasonCategory),
      'userReasonText': serializer.toJson<String?>(userReasonText),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  FailureRecordRow copyWith({
    String? id,
    String? missionId,
    String? trigger,
    int? occurredAt,
    Value<String?> userReasonCategory = const Value.absent(),
    Value<String?> userReasonText = const Value.absent(),
    int? createdAt,
  }) => FailureRecordRow(
    id: id ?? this.id,
    missionId: missionId ?? this.missionId,
    trigger: trigger ?? this.trigger,
    occurredAt: occurredAt ?? this.occurredAt,
    userReasonCategory: userReasonCategory.present
        ? userReasonCategory.value
        : this.userReasonCategory,
    userReasonText: userReasonText.present
        ? userReasonText.value
        : this.userReasonText,
    createdAt: createdAt ?? this.createdAt,
  );
  FailureRecordRow copyWithCompanion(FailureRecordsCompanion data) {
    return FailureRecordRow(
      id: data.id.present ? data.id.value : this.id,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      trigger: data.trigger.present ? data.trigger.value : this.trigger,
      occurredAt: data.occurredAt.present
          ? data.occurredAt.value
          : this.occurredAt,
      userReasonCategory: data.userReasonCategory.present
          ? data.userReasonCategory.value
          : this.userReasonCategory,
      userReasonText: data.userReasonText.present
          ? data.userReasonText.value
          : this.userReasonText,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('FailureRecordRow(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('trigger: $trigger, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('userReasonCategory: $userReasonCategory, ')
          ..write('userReasonText: $userReasonText, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    missionId,
    trigger,
    occurredAt,
    userReasonCategory,
    userReasonText,
    createdAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is FailureRecordRow &&
          other.id == this.id &&
          other.missionId == this.missionId &&
          other.trigger == this.trigger &&
          other.occurredAt == this.occurredAt &&
          other.userReasonCategory == this.userReasonCategory &&
          other.userReasonText == this.userReasonText &&
          other.createdAt == this.createdAt);
}

class FailureRecordsCompanion extends UpdateCompanion<FailureRecordRow> {
  final Value<String> id;
  final Value<String> missionId;
  final Value<String> trigger;
  final Value<int> occurredAt;
  final Value<String?> userReasonCategory;
  final Value<String?> userReasonText;
  final Value<int> createdAt;
  final Value<int> rowid;
  const FailureRecordsCompanion({
    this.id = const Value.absent(),
    this.missionId = const Value.absent(),
    this.trigger = const Value.absent(),
    this.occurredAt = const Value.absent(),
    this.userReasonCategory = const Value.absent(),
    this.userReasonText = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  FailureRecordsCompanion.insert({
    required String id,
    required String missionId,
    required String trigger,
    required int occurredAt,
    this.userReasonCategory = const Value.absent(),
    this.userReasonText = const Value.absent(),
    required int createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       missionId = Value(missionId),
       trigger = Value(trigger),
       occurredAt = Value(occurredAt),
       createdAt = Value(createdAt);
  static Insertable<FailureRecordRow> custom({
    Expression<String>? id,
    Expression<String>? missionId,
    Expression<String>? trigger,
    Expression<int>? occurredAt,
    Expression<String>? userReasonCategory,
    Expression<String>? userReasonText,
    Expression<int>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (missionId != null) 'mission_id': missionId,
      if (trigger != null) 'trigger': trigger,
      if (occurredAt != null) 'occurred_at': occurredAt,
      if (userReasonCategory != null)
        'user_reason_category': userReasonCategory,
      if (userReasonText != null) 'user_reason_text': userReasonText,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  FailureRecordsCompanion copyWith({
    Value<String>? id,
    Value<String>? missionId,
    Value<String>? trigger,
    Value<int>? occurredAt,
    Value<String?>? userReasonCategory,
    Value<String?>? userReasonText,
    Value<int>? createdAt,
    Value<int>? rowid,
  }) {
    return FailureRecordsCompanion(
      id: id ?? this.id,
      missionId: missionId ?? this.missionId,
      trigger: trigger ?? this.trigger,
      occurredAt: occurredAt ?? this.occurredAt,
      userReasonCategory: userReasonCategory ?? this.userReasonCategory,
      userReasonText: userReasonText ?? this.userReasonText,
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
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (trigger.present) {
      map['trigger'] = Variable<String>(trigger.value);
    }
    if (occurredAt.present) {
      map['occurred_at'] = Variable<int>(occurredAt.value);
    }
    if (userReasonCategory.present) {
      map['user_reason_category'] = Variable<String>(userReasonCategory.value);
    }
    if (userReasonText.present) {
      map['user_reason_text'] = Variable<String>(userReasonText.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('FailureRecordsCompanion(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('trigger: $trigger, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('userReasonCategory: $userReasonCategory, ')
          ..write('userReasonText: $userReasonText, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $EvidenceRecordsTable extends EvidenceRecords
    with TableInfo<$EvidenceRecordsTable, EvidenceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $EvidenceRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _submissionIdMeta = const VerificationMeta(
    'submissionId',
  );
  @override
  late final GeneratedColumn<String> submissionId = GeneratedColumn<String>(
    'submission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _recordIdMeta = const VerificationMeta(
    'recordId',
  );
  @override
  late final GeneratedColumn<String> recordId = GeneratedColumn<String>(
    'record_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _attachmentStorageKeyMeta =
      const VerificationMeta('attachmentStorageKey');
  @override
  late final GeneratedColumn<String> attachmentStorageKey =
      GeneratedColumn<String>(
        'attachment_storage_key',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _attachmentFileNameMeta =
      const VerificationMeta('attachmentFileName');
  @override
  late final GeneratedColumn<String> attachmentFileName =
      GeneratedColumn<String>(
        'attachment_file_name',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _attachmentMimeTypeMeta =
      const VerificationMeta('attachmentMimeType');
  @override
  late final GeneratedColumn<String> attachmentMimeType =
      GeneratedColumn<String>(
        'attachment_mime_type',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _capturedAtMeta = const VerificationMeta(
    'capturedAt',
  );
  @override
  late final GeneratedColumn<int> capturedAt = GeneratedColumn<int>(
    'captured_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _submittedAtMeta = const VerificationMeta(
    'submittedAt',
  );
  @override
  late final GeneratedColumn<int> submittedAt = GeneratedColumn<int>(
    'submitted_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _supersedesEvidenceIdMeta =
      const VerificationMeta('supersedesEvidenceId');
  @override
  late final GeneratedColumn<String> supersedesEvidenceId =
      GeneratedColumn<String>(
        'supersedes_evidence_id',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultConstraints: GeneratedColumn.constraintIsAlways(
          'UNIQUE REFERENCES evidence_records (id)',
        ),
      );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    missionId,
    submissionId,
    recordId,
    type,
    source,
    content,
    attachmentStorageKey,
    attachmentFileName,
    attachmentMimeType,
    capturedAt,
    submittedAt,
    supersedesEvidenceId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'evidence_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<EvidenceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_missionIdMeta);
    }
    if (data.containsKey('submission_id')) {
      context.handle(
        _submissionIdMeta,
        submissionId.isAcceptableOrUnknown(
          data['submission_id']!,
          _submissionIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_submissionIdMeta);
    }
    if (data.containsKey('record_id')) {
      context.handle(
        _recordIdMeta,
        recordId.isAcceptableOrUnknown(data['record_id']!, _recordIdMeta),
      );
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    }
    if (data.containsKey('attachment_storage_key')) {
      context.handle(
        _attachmentStorageKeyMeta,
        attachmentStorageKey.isAcceptableOrUnknown(
          data['attachment_storage_key']!,
          _attachmentStorageKeyMeta,
        ),
      );
    }
    if (data.containsKey('attachment_file_name')) {
      context.handle(
        _attachmentFileNameMeta,
        attachmentFileName.isAcceptableOrUnknown(
          data['attachment_file_name']!,
          _attachmentFileNameMeta,
        ),
      );
    }
    if (data.containsKey('attachment_mime_type')) {
      context.handle(
        _attachmentMimeTypeMeta,
        attachmentMimeType.isAcceptableOrUnknown(
          data['attachment_mime_type']!,
          _attachmentMimeTypeMeta,
        ),
      );
    }
    if (data.containsKey('captured_at')) {
      context.handle(
        _capturedAtMeta,
        capturedAt.isAcceptableOrUnknown(data['captured_at']!, _capturedAtMeta),
      );
    }
    if (data.containsKey('submitted_at')) {
      context.handle(
        _submittedAtMeta,
        submittedAt.isAcceptableOrUnknown(
          data['submitted_at']!,
          _submittedAtMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_submittedAtMeta);
    }
    if (data.containsKey('supersedes_evidence_id')) {
      context.handle(
        _supersedesEvidenceIdMeta,
        supersedesEvidenceId.isAcceptableOrUnknown(
          data['supersedes_evidence_id']!,
          _supersedesEvidenceIdMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  EvidenceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return EvidenceRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      )!,
      submissionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}submission_id'],
      )!,
      recordId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}record_id'],
      ),
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      ),
      attachmentStorageKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachment_storage_key'],
      ),
      attachmentFileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachment_file_name'],
      ),
      attachmentMimeType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachment_mime_type'],
      ),
      capturedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}captured_at'],
      ),
      submittedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}submitted_at'],
      )!,
      supersedesEvidenceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}supersedes_evidence_id'],
      ),
    );
  }

  @override
  $EvidenceRecordsTable createAlias(String alias) {
    return $EvidenceRecordsTable(attachedDatabase, alias);
  }
}

class EvidenceRow extends DataClass implements Insertable<EvidenceRow> {
  final String id;
  final String missionId;
  final String submissionId;
  final String? recordId;
  final String type;
  final String source;
  final String? content;
  final String? attachmentStorageKey;
  final String? attachmentFileName;
  final String? attachmentMimeType;
  final int? capturedAt;
  final int submittedAt;
  final String? supersedesEvidenceId;
  const EvidenceRow({
    required this.id,
    required this.missionId,
    required this.submissionId,
    this.recordId,
    required this.type,
    required this.source,
    this.content,
    this.attachmentStorageKey,
    this.attachmentFileName,
    this.attachmentMimeType,
    this.capturedAt,
    required this.submittedAt,
    this.supersedesEvidenceId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['mission_id'] = Variable<String>(missionId);
    map['submission_id'] = Variable<String>(submissionId);
    if (!nullToAbsent || recordId != null) {
      map['record_id'] = Variable<String>(recordId);
    }
    map['type'] = Variable<String>(type);
    map['source'] = Variable<String>(source);
    if (!nullToAbsent || content != null) {
      map['content'] = Variable<String>(content);
    }
    if (!nullToAbsent || attachmentStorageKey != null) {
      map['attachment_storage_key'] = Variable<String>(attachmentStorageKey);
    }
    if (!nullToAbsent || attachmentFileName != null) {
      map['attachment_file_name'] = Variable<String>(attachmentFileName);
    }
    if (!nullToAbsent || attachmentMimeType != null) {
      map['attachment_mime_type'] = Variable<String>(attachmentMimeType);
    }
    if (!nullToAbsent || capturedAt != null) {
      map['captured_at'] = Variable<int>(capturedAt);
    }
    map['submitted_at'] = Variable<int>(submittedAt);
    if (!nullToAbsent || supersedesEvidenceId != null) {
      map['supersedes_evidence_id'] = Variable<String>(supersedesEvidenceId);
    }
    return map;
  }

  EvidenceRecordsCompanion toCompanion(bool nullToAbsent) {
    return EvidenceRecordsCompanion(
      id: Value(id),
      missionId: Value(missionId),
      submissionId: Value(submissionId),
      recordId: recordId == null && nullToAbsent
          ? const Value.absent()
          : Value(recordId),
      type: Value(type),
      source: Value(source),
      content: content == null && nullToAbsent
          ? const Value.absent()
          : Value(content),
      attachmentStorageKey: attachmentStorageKey == null && nullToAbsent
          ? const Value.absent()
          : Value(attachmentStorageKey),
      attachmentFileName: attachmentFileName == null && nullToAbsent
          ? const Value.absent()
          : Value(attachmentFileName),
      attachmentMimeType: attachmentMimeType == null && nullToAbsent
          ? const Value.absent()
          : Value(attachmentMimeType),
      capturedAt: capturedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(capturedAt),
      submittedAt: Value(submittedAt),
      supersedesEvidenceId: supersedesEvidenceId == null && nullToAbsent
          ? const Value.absent()
          : Value(supersedesEvidenceId),
    );
  }

  factory EvidenceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return EvidenceRow(
      id: serializer.fromJson<String>(json['id']),
      missionId: serializer.fromJson<String>(json['missionId']),
      submissionId: serializer.fromJson<String>(json['submissionId']),
      recordId: serializer.fromJson<String?>(json['recordId']),
      type: serializer.fromJson<String>(json['type']),
      source: serializer.fromJson<String>(json['source']),
      content: serializer.fromJson<String?>(json['content']),
      attachmentStorageKey: serializer.fromJson<String?>(
        json['attachmentStorageKey'],
      ),
      attachmentFileName: serializer.fromJson<String?>(
        json['attachmentFileName'],
      ),
      attachmentMimeType: serializer.fromJson<String?>(
        json['attachmentMimeType'],
      ),
      capturedAt: serializer.fromJson<int?>(json['capturedAt']),
      submittedAt: serializer.fromJson<int>(json['submittedAt']),
      supersedesEvidenceId: serializer.fromJson<String?>(
        json['supersedesEvidenceId'],
      ),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'missionId': serializer.toJson<String>(missionId),
      'submissionId': serializer.toJson<String>(submissionId),
      'recordId': serializer.toJson<String?>(recordId),
      'type': serializer.toJson<String>(type),
      'source': serializer.toJson<String>(source),
      'content': serializer.toJson<String?>(content),
      'attachmentStorageKey': serializer.toJson<String?>(attachmentStorageKey),
      'attachmentFileName': serializer.toJson<String?>(attachmentFileName),
      'attachmentMimeType': serializer.toJson<String?>(attachmentMimeType),
      'capturedAt': serializer.toJson<int?>(capturedAt),
      'submittedAt': serializer.toJson<int>(submittedAt),
      'supersedesEvidenceId': serializer.toJson<String?>(supersedesEvidenceId),
    };
  }

  EvidenceRow copyWith({
    String? id,
    String? missionId,
    String? submissionId,
    Value<String?> recordId = const Value.absent(),
    String? type,
    String? source,
    Value<String?> content = const Value.absent(),
    Value<String?> attachmentStorageKey = const Value.absent(),
    Value<String?> attachmentFileName = const Value.absent(),
    Value<String?> attachmentMimeType = const Value.absent(),
    Value<int?> capturedAt = const Value.absent(),
    int? submittedAt,
    Value<String?> supersedesEvidenceId = const Value.absent(),
  }) => EvidenceRow(
    id: id ?? this.id,
    missionId: missionId ?? this.missionId,
    submissionId: submissionId ?? this.submissionId,
    recordId: recordId.present ? recordId.value : this.recordId,
    type: type ?? this.type,
    source: source ?? this.source,
    content: content.present ? content.value : this.content,
    attachmentStorageKey: attachmentStorageKey.present
        ? attachmentStorageKey.value
        : this.attachmentStorageKey,
    attachmentFileName: attachmentFileName.present
        ? attachmentFileName.value
        : this.attachmentFileName,
    attachmentMimeType: attachmentMimeType.present
        ? attachmentMimeType.value
        : this.attachmentMimeType,
    capturedAt: capturedAt.present ? capturedAt.value : this.capturedAt,
    submittedAt: submittedAt ?? this.submittedAt,
    supersedesEvidenceId: supersedesEvidenceId.present
        ? supersedesEvidenceId.value
        : this.supersedesEvidenceId,
  );
  EvidenceRow copyWithCompanion(EvidenceRecordsCompanion data) {
    return EvidenceRow(
      id: data.id.present ? data.id.value : this.id,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      submissionId: data.submissionId.present
          ? data.submissionId.value
          : this.submissionId,
      recordId: data.recordId.present ? data.recordId.value : this.recordId,
      type: data.type.present ? data.type.value : this.type,
      source: data.source.present ? data.source.value : this.source,
      content: data.content.present ? data.content.value : this.content,
      attachmentStorageKey: data.attachmentStorageKey.present
          ? data.attachmentStorageKey.value
          : this.attachmentStorageKey,
      attachmentFileName: data.attachmentFileName.present
          ? data.attachmentFileName.value
          : this.attachmentFileName,
      attachmentMimeType: data.attachmentMimeType.present
          ? data.attachmentMimeType.value
          : this.attachmentMimeType,
      capturedAt: data.capturedAt.present
          ? data.capturedAt.value
          : this.capturedAt,
      submittedAt: data.submittedAt.present
          ? data.submittedAt.value
          : this.submittedAt,
      supersedesEvidenceId: data.supersedesEvidenceId.present
          ? data.supersedesEvidenceId.value
          : this.supersedesEvidenceId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('EvidenceRow(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('submissionId: $submissionId, ')
          ..write('recordId: $recordId, ')
          ..write('type: $type, ')
          ..write('source: $source, ')
          ..write('content: $content, ')
          ..write('attachmentStorageKey: $attachmentStorageKey, ')
          ..write('attachmentFileName: $attachmentFileName, ')
          ..write('attachmentMimeType: $attachmentMimeType, ')
          ..write('capturedAt: $capturedAt, ')
          ..write('submittedAt: $submittedAt, ')
          ..write('supersedesEvidenceId: $supersedesEvidenceId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    missionId,
    submissionId,
    recordId,
    type,
    source,
    content,
    attachmentStorageKey,
    attachmentFileName,
    attachmentMimeType,
    capturedAt,
    submittedAt,
    supersedesEvidenceId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is EvidenceRow &&
          other.id == this.id &&
          other.missionId == this.missionId &&
          other.submissionId == this.submissionId &&
          other.recordId == this.recordId &&
          other.type == this.type &&
          other.source == this.source &&
          other.content == this.content &&
          other.attachmentStorageKey == this.attachmentStorageKey &&
          other.attachmentFileName == this.attachmentFileName &&
          other.attachmentMimeType == this.attachmentMimeType &&
          other.capturedAt == this.capturedAt &&
          other.submittedAt == this.submittedAt &&
          other.supersedesEvidenceId == this.supersedesEvidenceId);
}

class EvidenceRecordsCompanion extends UpdateCompanion<EvidenceRow> {
  final Value<String> id;
  final Value<String> missionId;
  final Value<String> submissionId;
  final Value<String?> recordId;
  final Value<String> type;
  final Value<String> source;
  final Value<String?> content;
  final Value<String?> attachmentStorageKey;
  final Value<String?> attachmentFileName;
  final Value<String?> attachmentMimeType;
  final Value<int?> capturedAt;
  final Value<int> submittedAt;
  final Value<String?> supersedesEvidenceId;
  final Value<int> rowid;
  const EvidenceRecordsCompanion({
    this.id = const Value.absent(),
    this.missionId = const Value.absent(),
    this.submissionId = const Value.absent(),
    this.recordId = const Value.absent(),
    this.type = const Value.absent(),
    this.source = const Value.absent(),
    this.content = const Value.absent(),
    this.attachmentStorageKey = const Value.absent(),
    this.attachmentFileName = const Value.absent(),
    this.attachmentMimeType = const Value.absent(),
    this.capturedAt = const Value.absent(),
    this.submittedAt = const Value.absent(),
    this.supersedesEvidenceId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  EvidenceRecordsCompanion.insert({
    required String id,
    required String missionId,
    required String submissionId,
    this.recordId = const Value.absent(),
    required String type,
    required String source,
    this.content = const Value.absent(),
    this.attachmentStorageKey = const Value.absent(),
    this.attachmentFileName = const Value.absent(),
    this.attachmentMimeType = const Value.absent(),
    this.capturedAt = const Value.absent(),
    required int submittedAt,
    this.supersedesEvidenceId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       missionId = Value(missionId),
       submissionId = Value(submissionId),
       type = Value(type),
       source = Value(source),
       submittedAt = Value(submittedAt);
  static Insertable<EvidenceRow> custom({
    Expression<String>? id,
    Expression<String>? missionId,
    Expression<String>? submissionId,
    Expression<String>? recordId,
    Expression<String>? type,
    Expression<String>? source,
    Expression<String>? content,
    Expression<String>? attachmentStorageKey,
    Expression<String>? attachmentFileName,
    Expression<String>? attachmentMimeType,
    Expression<int>? capturedAt,
    Expression<int>? submittedAt,
    Expression<String>? supersedesEvidenceId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (missionId != null) 'mission_id': missionId,
      if (submissionId != null) 'submission_id': submissionId,
      if (recordId != null) 'record_id': recordId,
      if (type != null) 'type': type,
      if (source != null) 'source': source,
      if (content != null) 'content': content,
      if (attachmentStorageKey != null)
        'attachment_storage_key': attachmentStorageKey,
      if (attachmentFileName != null)
        'attachment_file_name': attachmentFileName,
      if (attachmentMimeType != null)
        'attachment_mime_type': attachmentMimeType,
      if (capturedAt != null) 'captured_at': capturedAt,
      if (submittedAt != null) 'submitted_at': submittedAt,
      if (supersedesEvidenceId != null)
        'supersedes_evidence_id': supersedesEvidenceId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  EvidenceRecordsCompanion copyWith({
    Value<String>? id,
    Value<String>? missionId,
    Value<String>? submissionId,
    Value<String?>? recordId,
    Value<String>? type,
    Value<String>? source,
    Value<String?>? content,
    Value<String?>? attachmentStorageKey,
    Value<String?>? attachmentFileName,
    Value<String?>? attachmentMimeType,
    Value<int?>? capturedAt,
    Value<int>? submittedAt,
    Value<String?>? supersedesEvidenceId,
    Value<int>? rowid,
  }) {
    return EvidenceRecordsCompanion(
      id: id ?? this.id,
      missionId: missionId ?? this.missionId,
      submissionId: submissionId ?? this.submissionId,
      recordId: recordId ?? this.recordId,
      type: type ?? this.type,
      source: source ?? this.source,
      content: content ?? this.content,
      attachmentStorageKey: attachmentStorageKey ?? this.attachmentStorageKey,
      attachmentFileName: attachmentFileName ?? this.attachmentFileName,
      attachmentMimeType: attachmentMimeType ?? this.attachmentMimeType,
      capturedAt: capturedAt ?? this.capturedAt,
      submittedAt: submittedAt ?? this.submittedAt,
      supersedesEvidenceId: supersedesEvidenceId ?? this.supersedesEvidenceId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (submissionId.present) {
      map['submission_id'] = Variable<String>(submissionId.value);
    }
    if (recordId.present) {
      map['record_id'] = Variable<String>(recordId.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (attachmentStorageKey.present) {
      map['attachment_storage_key'] = Variable<String>(
        attachmentStorageKey.value,
      );
    }
    if (attachmentFileName.present) {
      map['attachment_file_name'] = Variable<String>(attachmentFileName.value);
    }
    if (attachmentMimeType.present) {
      map['attachment_mime_type'] = Variable<String>(attachmentMimeType.value);
    }
    if (capturedAt.present) {
      map['captured_at'] = Variable<int>(capturedAt.value);
    }
    if (submittedAt.present) {
      map['submitted_at'] = Variable<int>(submittedAt.value);
    }
    if (supersedesEvidenceId.present) {
      map['supersedes_evidence_id'] = Variable<String>(
        supersedesEvidenceId.value,
      );
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('EvidenceRecordsCompanion(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('submissionId: $submissionId, ')
          ..write('recordId: $recordId, ')
          ..write('type: $type, ')
          ..write('source: $source, ')
          ..write('content: $content, ')
          ..write('attachmentStorageKey: $attachmentStorageKey, ')
          ..write('attachmentFileName: $attachmentFileName, ')
          ..write('attachmentMimeType: $attachmentMimeType, ')
          ..write('capturedAt: $capturedAt, ')
          ..write('submittedAt: $submittedAt, ')
          ..write('supersedesEvidenceId: $supersedesEvidenceId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AssistantSessionsTable extends AssistantSessions
    with TableInfo<$AssistantSessionsTable, AssistantSession> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AssistantSessionsTable(this.attachedDatabase, [this._alias]);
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
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _nodeIdMeta = const VerificationMeta('nodeId');
  @override
  late final GeneratedColumn<String> nodeId = GeneratedColumn<String>(
    'node_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _writerTokenMeta = const VerificationMeta(
    'writerToken',
  );
  @override
  late final GeneratedColumn<String> writerToken = GeneratedColumn<String>(
    'writer_token',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _writerLeaseUntilMeta = const VerificationMeta(
    'writerLeaseUntil',
  );
  @override
  late final GeneratedColumn<int> writerLeaseUntil = GeneratedColumn<int>(
    'writer_lease_until',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    createdAt,
    updatedAt,
    missionId,
    nodeId,
    goalId,
    writerToken,
    writerLeaseUntil,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'assistant_sessions';
  @override
  VerificationContext validateIntegrity(
    Insertable<AssistantSession> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    }
    if (data.containsKey('node_id')) {
      context.handle(
        _nodeIdMeta,
        nodeId.isAcceptableOrUnknown(data['node_id']!, _nodeIdMeta),
      );
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('writer_token')) {
      context.handle(
        _writerTokenMeta,
        writerToken.isAcceptableOrUnknown(
          data['writer_token']!,
          _writerTokenMeta,
        ),
      );
    }
    if (data.containsKey('writer_lease_until')) {
      context.handle(
        _writerLeaseUntilMeta,
        writerLeaseUntil.isAcceptableOrUnknown(
          data['writer_lease_until']!,
          _writerLeaseUntilMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AssistantSession map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AssistantSession(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      ),
      nodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}node_id'],
      ),
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      writerToken: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}writer_token'],
      ),
      writerLeaseUntil: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}writer_lease_until'],
      ),
    );
  }

  @override
  $AssistantSessionsTable createAlias(String alias) {
    return $AssistantSessionsTable(attachedDatabase, alias);
  }
}

class AssistantSession extends DataClass
    implements Insertable<AssistantSession> {
  final String id;
  final String title;
  final int createdAt;
  final int updatedAt;
  final String? missionId;
  final String? nodeId;
  final String? goalId;
  final String? writerToken;
  final int? writerLeaseUntil;
  const AssistantSession({
    required this.id,
    required this.title,
    required this.createdAt,
    required this.updatedAt,
    this.missionId,
    this.nodeId,
    this.goalId,
    this.writerToken,
    this.writerLeaseUntil,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    if (!nullToAbsent || missionId != null) {
      map['mission_id'] = Variable<String>(missionId);
    }
    if (!nullToAbsent || nodeId != null) {
      map['node_id'] = Variable<String>(nodeId);
    }
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    if (!nullToAbsent || writerToken != null) {
      map['writer_token'] = Variable<String>(writerToken);
    }
    if (!nullToAbsent || writerLeaseUntil != null) {
      map['writer_lease_until'] = Variable<int>(writerLeaseUntil);
    }
    return map;
  }

  AssistantSessionsCompanion toCompanion(bool nullToAbsent) {
    return AssistantSessionsCompanion(
      id: Value(id),
      title: Value(title),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      missionId: missionId == null && nullToAbsent
          ? const Value.absent()
          : Value(missionId),
      nodeId: nodeId == null && nullToAbsent
          ? const Value.absent()
          : Value(nodeId),
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      writerToken: writerToken == null && nullToAbsent
          ? const Value.absent()
          : Value(writerToken),
      writerLeaseUntil: writerLeaseUntil == null && nullToAbsent
          ? const Value.absent()
          : Value(writerLeaseUntil),
    );
  }

  factory AssistantSession.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AssistantSession(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
      missionId: serializer.fromJson<String?>(json['missionId']),
      nodeId: serializer.fromJson<String?>(json['nodeId']),
      goalId: serializer.fromJson<String?>(json['goalId']),
      writerToken: serializer.fromJson<String?>(json['writerToken']),
      writerLeaseUntil: serializer.fromJson<int?>(json['writerLeaseUntil']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
      'missionId': serializer.toJson<String?>(missionId),
      'nodeId': serializer.toJson<String?>(nodeId),
      'goalId': serializer.toJson<String?>(goalId),
      'writerToken': serializer.toJson<String?>(writerToken),
      'writerLeaseUntil': serializer.toJson<int?>(writerLeaseUntil),
    };
  }

  AssistantSession copyWith({
    String? id,
    String? title,
    int? createdAt,
    int? updatedAt,
    Value<String?> missionId = const Value.absent(),
    Value<String?> nodeId = const Value.absent(),
    Value<String?> goalId = const Value.absent(),
    Value<String?> writerToken = const Value.absent(),
    Value<int?> writerLeaseUntil = const Value.absent(),
  }) => AssistantSession(
    id: id ?? this.id,
    title: title ?? this.title,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    missionId: missionId.present ? missionId.value : this.missionId,
    nodeId: nodeId.present ? nodeId.value : this.nodeId,
    goalId: goalId.present ? goalId.value : this.goalId,
    writerToken: writerToken.present ? writerToken.value : this.writerToken,
    writerLeaseUntil: writerLeaseUntil.present
        ? writerLeaseUntil.value
        : this.writerLeaseUntil,
  );
  AssistantSession copyWithCompanion(AssistantSessionsCompanion data) {
    return AssistantSession(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      nodeId: data.nodeId.present ? data.nodeId.value : this.nodeId,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      writerToken: data.writerToken.present
          ? data.writerToken.value
          : this.writerToken,
      writerLeaseUntil: data.writerLeaseUntil.present
          ? data.writerLeaseUntil.value
          : this.writerLeaseUntil,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSession(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('missionId: $missionId, ')
          ..write('nodeId: $nodeId, ')
          ..write('goalId: $goalId, ')
          ..write('writerToken: $writerToken, ')
          ..write('writerLeaseUntil: $writerLeaseUntil')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    title,
    createdAt,
    updatedAt,
    missionId,
    nodeId,
    goalId,
    writerToken,
    writerLeaseUntil,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AssistantSession &&
          other.id == this.id &&
          other.title == this.title &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.missionId == this.missionId &&
          other.nodeId == this.nodeId &&
          other.goalId == this.goalId &&
          other.writerToken == this.writerToken &&
          other.writerLeaseUntil == this.writerLeaseUntil);
}

class AssistantSessionsCompanion extends UpdateCompanion<AssistantSession> {
  final Value<String> id;
  final Value<String> title;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<String?> missionId;
  final Value<String?> nodeId;
  final Value<String?> goalId;
  final Value<String?> writerToken;
  final Value<int?> writerLeaseUntil;
  final Value<int> rowid;
  const AssistantSessionsCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.missionId = const Value.absent(),
    this.nodeId = const Value.absent(),
    this.goalId = const Value.absent(),
    this.writerToken = const Value.absent(),
    this.writerLeaseUntil = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AssistantSessionsCompanion.insert({
    required String id,
    required String title,
    required int createdAt,
    required int updatedAt,
    this.missionId = const Value.absent(),
    this.nodeId = const Value.absent(),
    this.goalId = const Value.absent(),
    this.writerToken = const Value.absent(),
    this.writerLeaseUntil = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<AssistantSession> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<String>? missionId,
    Expression<String>? nodeId,
    Expression<String>? goalId,
    Expression<String>? writerToken,
    Expression<int>? writerLeaseUntil,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (missionId != null) 'mission_id': missionId,
      if (nodeId != null) 'node_id': nodeId,
      if (goalId != null) 'goal_id': goalId,
      if (writerToken != null) 'writer_token': writerToken,
      if (writerLeaseUntil != null) 'writer_lease_until': writerLeaseUntil,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AssistantSessionsCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<String?>? missionId,
    Value<String?>? nodeId,
    Value<String?>? goalId,
    Value<String?>? writerToken,
    Value<int?>? writerLeaseUntil,
    Value<int>? rowid,
  }) {
    return AssistantSessionsCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      missionId: missionId ?? this.missionId,
      nodeId: nodeId ?? this.nodeId,
      goalId: goalId ?? this.goalId,
      writerToken: writerToken ?? this.writerToken,
      writerLeaseUntil: writerLeaseUntil ?? this.writerLeaseUntil,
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
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (nodeId.present) {
      map['node_id'] = Variable<String>(nodeId.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (writerToken.present) {
      map['writer_token'] = Variable<String>(writerToken.value);
    }
    if (writerLeaseUntil.present) {
      map['writer_lease_until'] = Variable<int>(writerLeaseUntil.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSessionsCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('missionId: $missionId, ')
          ..write('nodeId: $nodeId, ')
          ..write('goalId: $goalId, ')
          ..write('writerToken: $writerToken, ')
          ..write('writerLeaseUntil: $writerLeaseUntil, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AssistantSessionRecordsTable extends AssistantSessionRecords
    with TableInfo<$AssistantSessionRecordsTable, AssistantSessionRecord> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AssistantSessionRecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sessionIdMeta = const VerificationMeta(
    'sessionId',
  );
  @override
  late final GeneratedColumn<String> sessionId = GeneratedColumn<String>(
    'session_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES assistant_sessions (id)',
    ),
  );
  static const VerificationMeta _sequenceMeta = const VerificationMeta(
    'sequence',
  );
  @override
  late final GeneratedColumn<int> sequence = GeneratedColumn<int>(
    'sequence',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timestampMeta = const VerificationMeta(
    'timestamp',
  );
  @override
  late final GeneratedColumn<int> timestamp = GeneratedColumn<int>(
    'timestamp',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dataMeta = const VerificationMeta('data');
  @override
  late final GeneratedColumn<String> data = GeneratedColumn<String>(
    'data',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _ignorableMeta = const VerificationMeta(
    'ignorable',
  );
  @override
  late final GeneratedColumn<bool> ignorable = GeneratedColumn<bool>(
    'ignorable',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("ignorable" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    sessionId,
    sequence,
    timestamp,
    type,
    data,
    version,
    ignorable,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'assistant_session_records';
  @override
  VerificationContext validateIntegrity(
    Insertable<AssistantSessionRecord> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('session_id')) {
      context.handle(
        _sessionIdMeta,
        sessionId.isAcceptableOrUnknown(data['session_id']!, _sessionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sessionIdMeta);
    }
    if (data.containsKey('sequence')) {
      context.handle(
        _sequenceMeta,
        sequence.isAcceptableOrUnknown(data['sequence']!, _sequenceMeta),
      );
    } else if (isInserting) {
      context.missing(_sequenceMeta);
    }
    if (data.containsKey('timestamp')) {
      context.handle(
        _timestampMeta,
        timestamp.isAcceptableOrUnknown(data['timestamp']!, _timestampMeta),
      );
    } else if (isInserting) {
      context.missing(_timestampMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('data')) {
      context.handle(
        _dataMeta,
        this.data.isAcceptableOrUnknown(data['data']!, _dataMeta),
      );
    } else if (isInserting) {
      context.missing(_dataMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    }
    if (data.containsKey('ignorable')) {
      context.handle(
        _ignorableMeta,
        ignorable.isAcceptableOrUnknown(data['ignorable']!, _ignorableMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sessionId, sequence};
  @override
  AssistantSessionRecord map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AssistantSessionRecord(
      sessionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}session_id'],
      )!,
      sequence: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sequence'],
      )!,
      timestamp: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}timestamp'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      data: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}data'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
      ignorable: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}ignorable'],
      )!,
    );
  }

  @override
  $AssistantSessionRecordsTable createAlias(String alias) {
    return $AssistantSessionRecordsTable(attachedDatabase, alias);
  }
}

class AssistantSessionRecord extends DataClass
    implements Insertable<AssistantSessionRecord> {
  final String sessionId;
  final int sequence;
  final int timestamp;
  final String type;
  final String data;
  final int version;
  final bool ignorable;
  const AssistantSessionRecord({
    required this.sessionId,
    required this.sequence,
    required this.timestamp,
    required this.type,
    required this.data,
    required this.version,
    required this.ignorable,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['session_id'] = Variable<String>(sessionId);
    map['sequence'] = Variable<int>(sequence);
    map['timestamp'] = Variable<int>(timestamp);
    map['type'] = Variable<String>(type);
    map['data'] = Variable<String>(data);
    map['version'] = Variable<int>(version);
    map['ignorable'] = Variable<bool>(ignorable);
    return map;
  }

  AssistantSessionRecordsCompanion toCompanion(bool nullToAbsent) {
    return AssistantSessionRecordsCompanion(
      sessionId: Value(sessionId),
      sequence: Value(sequence),
      timestamp: Value(timestamp),
      type: Value(type),
      data: Value(data),
      version: Value(version),
      ignorable: Value(ignorable),
    );
  }

  factory AssistantSessionRecord.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AssistantSessionRecord(
      sessionId: serializer.fromJson<String>(json['sessionId']),
      sequence: serializer.fromJson<int>(json['sequence']),
      timestamp: serializer.fromJson<int>(json['timestamp']),
      type: serializer.fromJson<String>(json['type']),
      data: serializer.fromJson<String>(json['data']),
      version: serializer.fromJson<int>(json['version']),
      ignorable: serializer.fromJson<bool>(json['ignorable']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sessionId': serializer.toJson<String>(sessionId),
      'sequence': serializer.toJson<int>(sequence),
      'timestamp': serializer.toJson<int>(timestamp),
      'type': serializer.toJson<String>(type),
      'data': serializer.toJson<String>(data),
      'version': serializer.toJson<int>(version),
      'ignorable': serializer.toJson<bool>(ignorable),
    };
  }

  AssistantSessionRecord copyWith({
    String? sessionId,
    int? sequence,
    int? timestamp,
    String? type,
    String? data,
    int? version,
    bool? ignorable,
  }) => AssistantSessionRecord(
    sessionId: sessionId ?? this.sessionId,
    sequence: sequence ?? this.sequence,
    timestamp: timestamp ?? this.timestamp,
    type: type ?? this.type,
    data: data ?? this.data,
    version: version ?? this.version,
    ignorable: ignorable ?? this.ignorable,
  );
  AssistantSessionRecord copyWithCompanion(
    AssistantSessionRecordsCompanion data,
  ) {
    return AssistantSessionRecord(
      sessionId: data.sessionId.present ? data.sessionId.value : this.sessionId,
      sequence: data.sequence.present ? data.sequence.value : this.sequence,
      timestamp: data.timestamp.present ? data.timestamp.value : this.timestamp,
      type: data.type.present ? data.type.value : this.type,
      data: data.data.present ? data.data.value : this.data,
      version: data.version.present ? data.version.value : this.version,
      ignorable: data.ignorable.present ? data.ignorable.value : this.ignorable,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSessionRecord(')
          ..write('sessionId: $sessionId, ')
          ..write('sequence: $sequence, ')
          ..write('timestamp: $timestamp, ')
          ..write('type: $type, ')
          ..write('data: $data, ')
          ..write('version: $version, ')
          ..write('ignorable: $ignorable')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    sessionId,
    sequence,
    timestamp,
    type,
    data,
    version,
    ignorable,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AssistantSessionRecord &&
          other.sessionId == this.sessionId &&
          other.sequence == this.sequence &&
          other.timestamp == this.timestamp &&
          other.type == this.type &&
          other.data == this.data &&
          other.version == this.version &&
          other.ignorable == this.ignorable);
}

class AssistantSessionRecordsCompanion
    extends UpdateCompanion<AssistantSessionRecord> {
  final Value<String> sessionId;
  final Value<int> sequence;
  final Value<int> timestamp;
  final Value<String> type;
  final Value<String> data;
  final Value<int> version;
  final Value<bool> ignorable;
  final Value<int> rowid;
  const AssistantSessionRecordsCompanion({
    this.sessionId = const Value.absent(),
    this.sequence = const Value.absent(),
    this.timestamp = const Value.absent(),
    this.type = const Value.absent(),
    this.data = const Value.absent(),
    this.version = const Value.absent(),
    this.ignorable = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AssistantSessionRecordsCompanion.insert({
    required String sessionId,
    required int sequence,
    required int timestamp,
    required String type,
    required String data,
    this.version = const Value.absent(),
    this.ignorable = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : sessionId = Value(sessionId),
       sequence = Value(sequence),
       timestamp = Value(timestamp),
       type = Value(type),
       data = Value(data);
  static Insertable<AssistantSessionRecord> custom({
    Expression<String>? sessionId,
    Expression<int>? sequence,
    Expression<int>? timestamp,
    Expression<String>? type,
    Expression<String>? data,
    Expression<int>? version,
    Expression<bool>? ignorable,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sessionId != null) 'session_id': sessionId,
      if (sequence != null) 'sequence': sequence,
      if (timestamp != null) 'timestamp': timestamp,
      if (type != null) 'type': type,
      if (data != null) 'data': data,
      if (version != null) 'version': version,
      if (ignorable != null) 'ignorable': ignorable,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AssistantSessionRecordsCompanion copyWith({
    Value<String>? sessionId,
    Value<int>? sequence,
    Value<int>? timestamp,
    Value<String>? type,
    Value<String>? data,
    Value<int>? version,
    Value<bool>? ignorable,
    Value<int>? rowid,
  }) {
    return AssistantSessionRecordsCompanion(
      sessionId: sessionId ?? this.sessionId,
      sequence: sequence ?? this.sequence,
      timestamp: timestamp ?? this.timestamp,
      type: type ?? this.type,
      data: data ?? this.data,
      version: version ?? this.version,
      ignorable: ignorable ?? this.ignorable,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sessionId.present) {
      map['session_id'] = Variable<String>(sessionId.value);
    }
    if (sequence.present) {
      map['sequence'] = Variable<int>(sequence.value);
    }
    if (timestamp.present) {
      map['timestamp'] = Variable<int>(timestamp.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (data.present) {
      map['data'] = Variable<String>(data.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (ignorable.present) {
      map['ignorable'] = Variable<bool>(ignorable.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSessionRecordsCompanion(')
          ..write('sessionId: $sessionId, ')
          ..write('sequence: $sequence, ')
          ..write('timestamp: $timestamp, ')
          ..write('type: $type, ')
          ..write('data: $data, ')
          ..write('version: $version, ')
          ..write('ignorable: $ignorable, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $OperationReceiptsTable extends OperationReceipts
    with TableInfo<$OperationReceiptsTable, OperationReceipt> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $OperationReceiptsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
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
  static const VerificationMeta _fingerprintMeta = const VerificationMeta(
    'fingerprint',
  );
  @override
  late final GeneratedColumn<String> fingerprint = GeneratedColumn<String>(
    'fingerprint',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _entityIdMeta = const VerificationMeta(
    'entityId',
  );
  @override
  late final GeneratedColumn<String> entityId = GeneratedColumn<String>(
    'entity_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _resultJsonMeta = const VerificationMeta(
    'resultJson',
  );
  @override
  late final GeneratedColumn<String> resultJson = GeneratedColumn<String>(
    'result_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    fingerprint,
    entityId,
    resultJson,
    createdAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'operation_receipts';
  @override
  VerificationContext validateIntegrity(
    Insertable<OperationReceipt> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('fingerprint')) {
      context.handle(
        _fingerprintMeta,
        fingerprint.isAcceptableOrUnknown(
          data['fingerprint']!,
          _fingerprintMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_fingerprintMeta);
    }
    if (data.containsKey('entity_id')) {
      context.handle(
        _entityIdMeta,
        entityId.isAcceptableOrUnknown(data['entity_id']!, _entityIdMeta),
      );
    } else if (isInserting) {
      context.missing(_entityIdMeta);
    }
    if (data.containsKey('result_json')) {
      context.handle(
        _resultJsonMeta,
        resultJson.isAcceptableOrUnknown(data['result_json']!, _resultJsonMeta),
      );
    } else if (isInserting) {
      context.missing(_resultJsonMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  OperationReceipt map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return OperationReceipt(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      fingerprint: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}fingerprint'],
      )!,
      entityId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}entity_id'],
      )!,
      resultJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}result_json'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
    );
  }

  @override
  $OperationReceiptsTable createAlias(String alias) {
    return $OperationReceiptsTable(attachedDatabase, alias);
  }
}

class OperationReceipt extends DataClass
    implements Insertable<OperationReceipt> {
  final String id;
  final String kind;
  final String fingerprint;
  final String entityId;
  final String resultJson;
  final int createdAt;
  const OperationReceipt({
    required this.id,
    required this.kind,
    required this.fingerprint,
    required this.entityId,
    required this.resultJson,
    required this.createdAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    map['fingerprint'] = Variable<String>(fingerprint);
    map['entity_id'] = Variable<String>(entityId);
    map['result_json'] = Variable<String>(resultJson);
    map['created_at'] = Variable<int>(createdAt);
    return map;
  }

  OperationReceiptsCompanion toCompanion(bool nullToAbsent) {
    return OperationReceiptsCompanion(
      id: Value(id),
      kind: Value(kind),
      fingerprint: Value(fingerprint),
      entityId: Value(entityId),
      resultJson: Value(resultJson),
      createdAt: Value(createdAt),
    );
  }

  factory OperationReceipt.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return OperationReceipt(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      fingerprint: serializer.fromJson<String>(json['fingerprint']),
      entityId: serializer.fromJson<String>(json['entityId']),
      resultJson: serializer.fromJson<String>(json['resultJson']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'fingerprint': serializer.toJson<String>(fingerprint),
      'entityId': serializer.toJson<String>(entityId),
      'resultJson': serializer.toJson<String>(resultJson),
      'createdAt': serializer.toJson<int>(createdAt),
    };
  }

  OperationReceipt copyWith({
    String? id,
    String? kind,
    String? fingerprint,
    String? entityId,
    String? resultJson,
    int? createdAt,
  }) => OperationReceipt(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    fingerprint: fingerprint ?? this.fingerprint,
    entityId: entityId ?? this.entityId,
    resultJson: resultJson ?? this.resultJson,
    createdAt: createdAt ?? this.createdAt,
  );
  OperationReceipt copyWithCompanion(OperationReceiptsCompanion data) {
    return OperationReceipt(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      fingerprint: data.fingerprint.present
          ? data.fingerprint.value
          : this.fingerprint,
      entityId: data.entityId.present ? data.entityId.value : this.entityId,
      resultJson: data.resultJson.present
          ? data.resultJson.value
          : this.resultJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('OperationReceipt(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('entityId: $entityId, ')
          ..write('resultJson: $resultJson, ')
          ..write('createdAt: $createdAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode =>
      Object.hash(id, kind, fingerprint, entityId, resultJson, createdAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is OperationReceipt &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.fingerprint == this.fingerprint &&
          other.entityId == this.entityId &&
          other.resultJson == this.resultJson &&
          other.createdAt == this.createdAt);
}

class OperationReceiptsCompanion extends UpdateCompanion<OperationReceipt> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String> fingerprint;
  final Value<String> entityId;
  final Value<String> resultJson;
  final Value<int> createdAt;
  final Value<int> rowid;
  const OperationReceiptsCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.fingerprint = const Value.absent(),
    this.entityId = const Value.absent(),
    this.resultJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  OperationReceiptsCompanion.insert({
    required String id,
    required String kind,
    required String fingerprint,
    required String entityId,
    required String resultJson,
    required int createdAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       fingerprint = Value(fingerprint),
       entityId = Value(entityId),
       resultJson = Value(resultJson),
       createdAt = Value(createdAt);
  static Insertable<OperationReceipt> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? fingerprint,
    Expression<String>? entityId,
    Expression<String>? resultJson,
    Expression<int>? createdAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (fingerprint != null) 'fingerprint': fingerprint,
      if (entityId != null) 'entity_id': entityId,
      if (resultJson != null) 'result_json': resultJson,
      if (createdAt != null) 'created_at': createdAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  OperationReceiptsCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String>? fingerprint,
    Value<String>? entityId,
    Value<String>? resultJson,
    Value<int>? createdAt,
    Value<int>? rowid,
  }) {
    return OperationReceiptsCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      fingerprint: fingerprint ?? this.fingerprint,
      entityId: entityId ?? this.entityId,
      resultJson: resultJson ?? this.resultJson,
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
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (fingerprint.present) {
      map['fingerprint'] = Variable<String>(fingerprint.value);
    }
    if (entityId.present) {
      map['entity_id'] = Variable<String>(entityId.value);
    }
    if (resultJson.present) {
      map['result_json'] = Variable<String>(resultJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('OperationReceiptsCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('fingerprint: $fingerprint, ')
          ..write('entityId: $entityId, ')
          ..write('resultJson: $resultJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $RecordsTable extends Records with TableInfo<$RecordsTable, RecordRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $RecordsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _typeMeta = const VerificationMeta('type');
  @override
  late final GeneratedColumn<String> type = GeneratedColumn<String>(
    'type',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _attachmentStorageKeyMeta =
      const VerificationMeta('attachmentStorageKey');
  @override
  late final GeneratedColumn<String> attachmentStorageKey =
      GeneratedColumn<String>(
        'attachment_storage_key',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
        defaultConstraints: GeneratedColumn.constraintIsAlways('UNIQUE'),
      );
  static const VerificationMeta _attachmentFileNameMeta =
      const VerificationMeta('attachmentFileName');
  @override
  late final GeneratedColumn<String> attachmentFileName =
      GeneratedColumn<String>(
        'attachment_file_name',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _attachmentMimeTypeMeta =
      const VerificationMeta('attachmentMimeType');
  @override
  late final GeneratedColumn<String> attachmentMimeType =
      GeneratedColumn<String>(
        'attachment_mime_type',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _capturedAtMeta = const VerificationMeta(
    'capturedAt',
  );
  @override
  late final GeneratedColumn<int> capturedAt = GeneratedColumn<int>(
    'captured_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _occurredAtMeta = const VerificationMeta(
    'occurredAt',
  );
  @override
  late final GeneratedColumn<int> occurredAt = GeneratedColumn<int>(
    'occurred_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
  );
  static const VerificationMeta _goalNodeIdMeta = const VerificationMeta(
    'goalNodeId',
  );
  @override
  late final GeneratedColumn<String> goalNodeId = GeneratedColumn<String>(
    'goal_node_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goal_nodes (id)',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    type,
    source,
    content,
    attachmentStorageKey,
    attachmentFileName,
    attachmentMimeType,
    capturedAt,
    occurredAt,
    createdAt,
    goalId,
    goalNodeId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'records';
  @override
  VerificationContext validateIntegrity(
    Insertable<RecordRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('type')) {
      context.handle(
        _typeMeta,
        type.isAcceptableOrUnknown(data['type']!, _typeMeta),
      );
    } else if (isInserting) {
      context.missing(_typeMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    }
    if (data.containsKey('attachment_storage_key')) {
      context.handle(
        _attachmentStorageKeyMeta,
        attachmentStorageKey.isAcceptableOrUnknown(
          data['attachment_storage_key']!,
          _attachmentStorageKeyMeta,
        ),
      );
    }
    if (data.containsKey('attachment_file_name')) {
      context.handle(
        _attachmentFileNameMeta,
        attachmentFileName.isAcceptableOrUnknown(
          data['attachment_file_name']!,
          _attachmentFileNameMeta,
        ),
      );
    }
    if (data.containsKey('attachment_mime_type')) {
      context.handle(
        _attachmentMimeTypeMeta,
        attachmentMimeType.isAcceptableOrUnknown(
          data['attachment_mime_type']!,
          _attachmentMimeTypeMeta,
        ),
      );
    }
    if (data.containsKey('captured_at')) {
      context.handle(
        _capturedAtMeta,
        capturedAt.isAcceptableOrUnknown(data['captured_at']!, _capturedAtMeta),
      );
    }
    if (data.containsKey('occurred_at')) {
      context.handle(
        _occurredAtMeta,
        occurredAt.isAcceptableOrUnknown(data['occurred_at']!, _occurredAtMeta),
      );
    } else if (isInserting) {
      context.missing(_occurredAtMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('goal_node_id')) {
      context.handle(
        _goalNodeIdMeta,
        goalNodeId.isAcceptableOrUnknown(
          data['goal_node_id']!,
          _goalNodeIdMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  RecordRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return RecordRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      type: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}type'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      ),
      attachmentStorageKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachment_storage_key'],
      ),
      attachmentFileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachment_file_name'],
      ),
      attachmentMimeType: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}attachment_mime_type'],
      ),
      capturedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}captured_at'],
      ),
      occurredAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}occurred_at'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      goalNodeId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_node_id'],
      ),
    );
  }

  @override
  $RecordsTable createAlias(String alias) {
    return $RecordsTable(attachedDatabase, alias);
  }
}

class RecordRow extends DataClass implements Insertable<RecordRow> {
  final String id;
  final String type;
  final String source;
  final String? content;
  final String? attachmentStorageKey;
  final String? attachmentFileName;
  final String? attachmentMimeType;
  final int? capturedAt;
  final int occurredAt;
  final int createdAt;
  final String? goalId;
  final String? goalNodeId;
  const RecordRow({
    required this.id,
    required this.type,
    required this.source,
    this.content,
    this.attachmentStorageKey,
    this.attachmentFileName,
    this.attachmentMimeType,
    this.capturedAt,
    required this.occurredAt,
    required this.createdAt,
    this.goalId,
    this.goalNodeId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['type'] = Variable<String>(type);
    map['source'] = Variable<String>(source);
    if (!nullToAbsent || content != null) {
      map['content'] = Variable<String>(content);
    }
    if (!nullToAbsent || attachmentStorageKey != null) {
      map['attachment_storage_key'] = Variable<String>(attachmentStorageKey);
    }
    if (!nullToAbsent || attachmentFileName != null) {
      map['attachment_file_name'] = Variable<String>(attachmentFileName);
    }
    if (!nullToAbsent || attachmentMimeType != null) {
      map['attachment_mime_type'] = Variable<String>(attachmentMimeType);
    }
    if (!nullToAbsent || capturedAt != null) {
      map['captured_at'] = Variable<int>(capturedAt);
    }
    map['occurred_at'] = Variable<int>(occurredAt);
    map['created_at'] = Variable<int>(createdAt);
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    if (!nullToAbsent || goalNodeId != null) {
      map['goal_node_id'] = Variable<String>(goalNodeId);
    }
    return map;
  }

  RecordsCompanion toCompanion(bool nullToAbsent) {
    return RecordsCompanion(
      id: Value(id),
      type: Value(type),
      source: Value(source),
      content: content == null && nullToAbsent
          ? const Value.absent()
          : Value(content),
      attachmentStorageKey: attachmentStorageKey == null && nullToAbsent
          ? const Value.absent()
          : Value(attachmentStorageKey),
      attachmentFileName: attachmentFileName == null && nullToAbsent
          ? const Value.absent()
          : Value(attachmentFileName),
      attachmentMimeType: attachmentMimeType == null && nullToAbsent
          ? const Value.absent()
          : Value(attachmentMimeType),
      capturedAt: capturedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(capturedAt),
      occurredAt: Value(occurredAt),
      createdAt: Value(createdAt),
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      goalNodeId: goalNodeId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalNodeId),
    );
  }

  factory RecordRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return RecordRow(
      id: serializer.fromJson<String>(json['id']),
      type: serializer.fromJson<String>(json['type']),
      source: serializer.fromJson<String>(json['source']),
      content: serializer.fromJson<String?>(json['content']),
      attachmentStorageKey: serializer.fromJson<String?>(
        json['attachmentStorageKey'],
      ),
      attachmentFileName: serializer.fromJson<String?>(
        json['attachmentFileName'],
      ),
      attachmentMimeType: serializer.fromJson<String?>(
        json['attachmentMimeType'],
      ),
      capturedAt: serializer.fromJson<int?>(json['capturedAt']),
      occurredAt: serializer.fromJson<int>(json['occurredAt']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      goalId: serializer.fromJson<String?>(json['goalId']),
      goalNodeId: serializer.fromJson<String?>(json['goalNodeId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'type': serializer.toJson<String>(type),
      'source': serializer.toJson<String>(source),
      'content': serializer.toJson<String?>(content),
      'attachmentStorageKey': serializer.toJson<String?>(attachmentStorageKey),
      'attachmentFileName': serializer.toJson<String?>(attachmentFileName),
      'attachmentMimeType': serializer.toJson<String?>(attachmentMimeType),
      'capturedAt': serializer.toJson<int?>(capturedAt),
      'occurredAt': serializer.toJson<int>(occurredAt),
      'createdAt': serializer.toJson<int>(createdAt),
      'goalId': serializer.toJson<String?>(goalId),
      'goalNodeId': serializer.toJson<String?>(goalNodeId),
    };
  }

  RecordRow copyWith({
    String? id,
    String? type,
    String? source,
    Value<String?> content = const Value.absent(),
    Value<String?> attachmentStorageKey = const Value.absent(),
    Value<String?> attachmentFileName = const Value.absent(),
    Value<String?> attachmentMimeType = const Value.absent(),
    Value<int?> capturedAt = const Value.absent(),
    int? occurredAt,
    int? createdAt,
    Value<String?> goalId = const Value.absent(),
    Value<String?> goalNodeId = const Value.absent(),
  }) => RecordRow(
    id: id ?? this.id,
    type: type ?? this.type,
    source: source ?? this.source,
    content: content.present ? content.value : this.content,
    attachmentStorageKey: attachmentStorageKey.present
        ? attachmentStorageKey.value
        : this.attachmentStorageKey,
    attachmentFileName: attachmentFileName.present
        ? attachmentFileName.value
        : this.attachmentFileName,
    attachmentMimeType: attachmentMimeType.present
        ? attachmentMimeType.value
        : this.attachmentMimeType,
    capturedAt: capturedAt.present ? capturedAt.value : this.capturedAt,
    occurredAt: occurredAt ?? this.occurredAt,
    createdAt: createdAt ?? this.createdAt,
    goalId: goalId.present ? goalId.value : this.goalId,
    goalNodeId: goalNodeId.present ? goalNodeId.value : this.goalNodeId,
  );
  RecordRow copyWithCompanion(RecordsCompanion data) {
    return RecordRow(
      id: data.id.present ? data.id.value : this.id,
      type: data.type.present ? data.type.value : this.type,
      source: data.source.present ? data.source.value : this.source,
      content: data.content.present ? data.content.value : this.content,
      attachmentStorageKey: data.attachmentStorageKey.present
          ? data.attachmentStorageKey.value
          : this.attachmentStorageKey,
      attachmentFileName: data.attachmentFileName.present
          ? data.attachmentFileName.value
          : this.attachmentFileName,
      attachmentMimeType: data.attachmentMimeType.present
          ? data.attachmentMimeType.value
          : this.attachmentMimeType,
      capturedAt: data.capturedAt.present
          ? data.capturedAt.value
          : this.capturedAt,
      occurredAt: data.occurredAt.present
          ? data.occurredAt.value
          : this.occurredAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      goalNodeId: data.goalNodeId.present
          ? data.goalNodeId.value
          : this.goalNodeId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('RecordRow(')
          ..write('id: $id, ')
          ..write('type: $type, ')
          ..write('source: $source, ')
          ..write('content: $content, ')
          ..write('attachmentStorageKey: $attachmentStorageKey, ')
          ..write('attachmentFileName: $attachmentFileName, ')
          ..write('attachmentMimeType: $attachmentMimeType, ')
          ..write('capturedAt: $capturedAt, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('goalId: $goalId, ')
          ..write('goalNodeId: $goalNodeId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    type,
    source,
    content,
    attachmentStorageKey,
    attachmentFileName,
    attachmentMimeType,
    capturedAt,
    occurredAt,
    createdAt,
    goalId,
    goalNodeId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is RecordRow &&
          other.id == this.id &&
          other.type == this.type &&
          other.source == this.source &&
          other.content == this.content &&
          other.attachmentStorageKey == this.attachmentStorageKey &&
          other.attachmentFileName == this.attachmentFileName &&
          other.attachmentMimeType == this.attachmentMimeType &&
          other.capturedAt == this.capturedAt &&
          other.occurredAt == this.occurredAt &&
          other.createdAt == this.createdAt &&
          other.goalId == this.goalId &&
          other.goalNodeId == this.goalNodeId);
}

class RecordsCompanion extends UpdateCompanion<RecordRow> {
  final Value<String> id;
  final Value<String> type;
  final Value<String> source;
  final Value<String?> content;
  final Value<String?> attachmentStorageKey;
  final Value<String?> attachmentFileName;
  final Value<String?> attachmentMimeType;
  final Value<int?> capturedAt;
  final Value<int> occurredAt;
  final Value<int> createdAt;
  final Value<String?> goalId;
  final Value<String?> goalNodeId;
  final Value<int> rowid;
  const RecordsCompanion({
    this.id = const Value.absent(),
    this.type = const Value.absent(),
    this.source = const Value.absent(),
    this.content = const Value.absent(),
    this.attachmentStorageKey = const Value.absent(),
    this.attachmentFileName = const Value.absent(),
    this.attachmentMimeType = const Value.absent(),
    this.capturedAt = const Value.absent(),
    this.occurredAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.goalId = const Value.absent(),
    this.goalNodeId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  RecordsCompanion.insert({
    required String id,
    required String type,
    required String source,
    this.content = const Value.absent(),
    this.attachmentStorageKey = const Value.absent(),
    this.attachmentFileName = const Value.absent(),
    this.attachmentMimeType = const Value.absent(),
    this.capturedAt = const Value.absent(),
    required int occurredAt,
    required int createdAt,
    this.goalId = const Value.absent(),
    this.goalNodeId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       type = Value(type),
       source = Value(source),
       occurredAt = Value(occurredAt),
       createdAt = Value(createdAt);
  static Insertable<RecordRow> custom({
    Expression<String>? id,
    Expression<String>? type,
    Expression<String>? source,
    Expression<String>? content,
    Expression<String>? attachmentStorageKey,
    Expression<String>? attachmentFileName,
    Expression<String>? attachmentMimeType,
    Expression<int>? capturedAt,
    Expression<int>? occurredAt,
    Expression<int>? createdAt,
    Expression<String>? goalId,
    Expression<String>? goalNodeId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (type != null) 'type': type,
      if (source != null) 'source': source,
      if (content != null) 'content': content,
      if (attachmentStorageKey != null)
        'attachment_storage_key': attachmentStorageKey,
      if (attachmentFileName != null)
        'attachment_file_name': attachmentFileName,
      if (attachmentMimeType != null)
        'attachment_mime_type': attachmentMimeType,
      if (capturedAt != null) 'captured_at': capturedAt,
      if (occurredAt != null) 'occurred_at': occurredAt,
      if (createdAt != null) 'created_at': createdAt,
      if (goalId != null) 'goal_id': goalId,
      if (goalNodeId != null) 'goal_node_id': goalNodeId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  RecordsCompanion copyWith({
    Value<String>? id,
    Value<String>? type,
    Value<String>? source,
    Value<String?>? content,
    Value<String?>? attachmentStorageKey,
    Value<String?>? attachmentFileName,
    Value<String?>? attachmentMimeType,
    Value<int?>? capturedAt,
    Value<int>? occurredAt,
    Value<int>? createdAt,
    Value<String?>? goalId,
    Value<String?>? goalNodeId,
    Value<int>? rowid,
  }) {
    return RecordsCompanion(
      id: id ?? this.id,
      type: type ?? this.type,
      source: source ?? this.source,
      content: content ?? this.content,
      attachmentStorageKey: attachmentStorageKey ?? this.attachmentStorageKey,
      attachmentFileName: attachmentFileName ?? this.attachmentFileName,
      attachmentMimeType: attachmentMimeType ?? this.attachmentMimeType,
      capturedAt: capturedAt ?? this.capturedAt,
      occurredAt: occurredAt ?? this.occurredAt,
      createdAt: createdAt ?? this.createdAt,
      goalId: goalId ?? this.goalId,
      goalNodeId: goalNodeId ?? this.goalNodeId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (type.present) {
      map['type'] = Variable<String>(type.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (attachmentStorageKey.present) {
      map['attachment_storage_key'] = Variable<String>(
        attachmentStorageKey.value,
      );
    }
    if (attachmentFileName.present) {
      map['attachment_file_name'] = Variable<String>(attachmentFileName.value);
    }
    if (attachmentMimeType.present) {
      map['attachment_mime_type'] = Variable<String>(attachmentMimeType.value);
    }
    if (capturedAt.present) {
      map['captured_at'] = Variable<int>(capturedAt.value);
    }
    if (occurredAt.present) {
      map['occurred_at'] = Variable<int>(occurredAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (goalNodeId.present) {
      map['goal_node_id'] = Variable<String>(goalNodeId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('RecordsCompanion(')
          ..write('id: $id, ')
          ..write('type: $type, ')
          ..write('source: $source, ')
          ..write('content: $content, ')
          ..write('attachmentStorageKey: $attachmentStorageKey, ')
          ..write('attachmentFileName: $attachmentFileName, ')
          ..write('attachmentMimeType: $attachmentMimeType, ')
          ..write('capturedAt: $capturedAt, ')
          ..write('occurredAt: $occurredAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('goalId: $goalId, ')
          ..write('goalNodeId: $goalNodeId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $UserExecutionReportsTable extends UserExecutionReports
    with TableInfo<$UserExecutionReportsTable, UserExecutionReportRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $UserExecutionReportsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES missions (id)',
    ),
  );
  static const VerificationMeta _occurrenceDateMeta = const VerificationMeta(
    'occurrenceDate',
  );
  @override
  late final GeneratedColumn<String> occurrenceDate = GeneratedColumn<String>(
    'occurrence_date',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _timeZoneIdMeta = const VerificationMeta(
    'timeZoneId',
  );
  @override
  late final GeneratedColumn<String> timeZoneId = GeneratedColumn<String>(
    'time_zone_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _actualStartMeta = const VerificationMeta(
    'actualStart',
  );
  @override
  late final GeneratedColumn<int> actualStart = GeneratedColumn<int>(
    'actual_start',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _actualEndMeta = const VerificationMeta(
    'actualEnd',
  );
  @override
  late final GeneratedColumn<int> actualEnd = GeneratedColumn<int>(
    'actual_end',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _reportedAtMeta = const VerificationMeta(
    'reportedAt',
  );
  @override
  late final GeneratedColumn<int> reportedAt = GeneratedColumn<int>(
    'reported_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _basisMeta = const VerificationMeta('basis');
  @override
  late final GeneratedColumn<String> basis = GeneratedColumn<String>(
    'basis',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _supersedesIdMeta = const VerificationMeta(
    'supersedesId',
  );
  @override
  late final GeneratedColumn<String> supersedesId = GeneratedColumn<String>(
    'supersedes_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'UNIQUE REFERENCES user_execution_reports (id)',
    ),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    missionId,
    occurrenceDate,
    timeZoneId,
    actualStart,
    actualEnd,
    reportedAt,
    basis,
    supersedesId,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'user_execution_reports';
  @override
  VerificationContext validateIntegrity(
    Insertable<UserExecutionReportRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    } else if (isInserting) {
      context.missing(_missionIdMeta);
    }
    if (data.containsKey('occurrence_date')) {
      context.handle(
        _occurrenceDateMeta,
        occurrenceDate.isAcceptableOrUnknown(
          data['occurrence_date']!,
          _occurrenceDateMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_occurrenceDateMeta);
    }
    if (data.containsKey('time_zone_id')) {
      context.handle(
        _timeZoneIdMeta,
        timeZoneId.isAcceptableOrUnknown(
          data['time_zone_id']!,
          _timeZoneIdMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_timeZoneIdMeta);
    }
    if (data.containsKey('actual_start')) {
      context.handle(
        _actualStartMeta,
        actualStart.isAcceptableOrUnknown(
          data['actual_start']!,
          _actualStartMeta,
        ),
      );
    }
    if (data.containsKey('actual_end')) {
      context.handle(
        _actualEndMeta,
        actualEnd.isAcceptableOrUnknown(data['actual_end']!, _actualEndMeta),
      );
    }
    if (data.containsKey('reported_at')) {
      context.handle(
        _reportedAtMeta,
        reportedAt.isAcceptableOrUnknown(data['reported_at']!, _reportedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_reportedAtMeta);
    }
    if (data.containsKey('basis')) {
      context.handle(
        _basisMeta,
        basis.isAcceptableOrUnknown(data['basis']!, _basisMeta),
      );
    } else if (isInserting) {
      context.missing(_basisMeta);
    }
    if (data.containsKey('supersedes_id')) {
      context.handle(
        _supersedesIdMeta,
        supersedesId.isAcceptableOrUnknown(
          data['supersedes_id']!,
          _supersedesIdMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  UserExecutionReportRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return UserExecutionReportRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      )!,
      occurrenceDate: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}occurrence_date'],
      )!,
      timeZoneId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}time_zone_id'],
      )!,
      actualStart: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}actual_start'],
      ),
      actualEnd: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}actual_end'],
      ),
      reportedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}reported_at'],
      )!,
      basis: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}basis'],
      )!,
      supersedesId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}supersedes_id'],
      ),
    );
  }

  @override
  $UserExecutionReportsTable createAlias(String alias) {
    return $UserExecutionReportsTable(attachedDatabase, alias);
  }
}

class UserExecutionReportRow extends DataClass
    implements Insertable<UserExecutionReportRow> {
  final String id;
  final String missionId;
  final String occurrenceDate;
  final String timeZoneId;
  final int? actualStart;
  final int? actualEnd;
  final int reportedAt;
  final String basis;
  final String? supersedesId;
  const UserExecutionReportRow({
    required this.id,
    required this.missionId,
    required this.occurrenceDate,
    required this.timeZoneId,
    this.actualStart,
    this.actualEnd,
    required this.reportedAt,
    required this.basis,
    this.supersedesId,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['mission_id'] = Variable<String>(missionId);
    map['occurrence_date'] = Variable<String>(occurrenceDate);
    map['time_zone_id'] = Variable<String>(timeZoneId);
    if (!nullToAbsent || actualStart != null) {
      map['actual_start'] = Variable<int>(actualStart);
    }
    if (!nullToAbsent || actualEnd != null) {
      map['actual_end'] = Variable<int>(actualEnd);
    }
    map['reported_at'] = Variable<int>(reportedAt);
    map['basis'] = Variable<String>(basis);
    if (!nullToAbsent || supersedesId != null) {
      map['supersedes_id'] = Variable<String>(supersedesId);
    }
    return map;
  }

  UserExecutionReportsCompanion toCompanion(bool nullToAbsent) {
    return UserExecutionReportsCompanion(
      id: Value(id),
      missionId: Value(missionId),
      occurrenceDate: Value(occurrenceDate),
      timeZoneId: Value(timeZoneId),
      actualStart: actualStart == null && nullToAbsent
          ? const Value.absent()
          : Value(actualStart),
      actualEnd: actualEnd == null && nullToAbsent
          ? const Value.absent()
          : Value(actualEnd),
      reportedAt: Value(reportedAt),
      basis: Value(basis),
      supersedesId: supersedesId == null && nullToAbsent
          ? const Value.absent()
          : Value(supersedesId),
    );
  }

  factory UserExecutionReportRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return UserExecutionReportRow(
      id: serializer.fromJson<String>(json['id']),
      missionId: serializer.fromJson<String>(json['missionId']),
      occurrenceDate: serializer.fromJson<String>(json['occurrenceDate']),
      timeZoneId: serializer.fromJson<String>(json['timeZoneId']),
      actualStart: serializer.fromJson<int?>(json['actualStart']),
      actualEnd: serializer.fromJson<int?>(json['actualEnd']),
      reportedAt: serializer.fromJson<int>(json['reportedAt']),
      basis: serializer.fromJson<String>(json['basis']),
      supersedesId: serializer.fromJson<String?>(json['supersedesId']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'missionId': serializer.toJson<String>(missionId),
      'occurrenceDate': serializer.toJson<String>(occurrenceDate),
      'timeZoneId': serializer.toJson<String>(timeZoneId),
      'actualStart': serializer.toJson<int?>(actualStart),
      'actualEnd': serializer.toJson<int?>(actualEnd),
      'reportedAt': serializer.toJson<int>(reportedAt),
      'basis': serializer.toJson<String>(basis),
      'supersedesId': serializer.toJson<String?>(supersedesId),
    };
  }

  UserExecutionReportRow copyWith({
    String? id,
    String? missionId,
    String? occurrenceDate,
    String? timeZoneId,
    Value<int?> actualStart = const Value.absent(),
    Value<int?> actualEnd = const Value.absent(),
    int? reportedAt,
    String? basis,
    Value<String?> supersedesId = const Value.absent(),
  }) => UserExecutionReportRow(
    id: id ?? this.id,
    missionId: missionId ?? this.missionId,
    occurrenceDate: occurrenceDate ?? this.occurrenceDate,
    timeZoneId: timeZoneId ?? this.timeZoneId,
    actualStart: actualStart.present ? actualStart.value : this.actualStart,
    actualEnd: actualEnd.present ? actualEnd.value : this.actualEnd,
    reportedAt: reportedAt ?? this.reportedAt,
    basis: basis ?? this.basis,
    supersedesId: supersedesId.present ? supersedesId.value : this.supersedesId,
  );
  UserExecutionReportRow copyWithCompanion(UserExecutionReportsCompanion data) {
    return UserExecutionReportRow(
      id: data.id.present ? data.id.value : this.id,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      occurrenceDate: data.occurrenceDate.present
          ? data.occurrenceDate.value
          : this.occurrenceDate,
      timeZoneId: data.timeZoneId.present
          ? data.timeZoneId.value
          : this.timeZoneId,
      actualStart: data.actualStart.present
          ? data.actualStart.value
          : this.actualStart,
      actualEnd: data.actualEnd.present ? data.actualEnd.value : this.actualEnd,
      reportedAt: data.reportedAt.present
          ? data.reportedAt.value
          : this.reportedAt,
      basis: data.basis.present ? data.basis.value : this.basis,
      supersedesId: data.supersedesId.present
          ? data.supersedesId.value
          : this.supersedesId,
    );
  }

  @override
  String toString() {
    return (StringBuffer('UserExecutionReportRow(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('timeZoneId: $timeZoneId, ')
          ..write('actualStart: $actualStart, ')
          ..write('actualEnd: $actualEnd, ')
          ..write('reportedAt: $reportedAt, ')
          ..write('basis: $basis, ')
          ..write('supersedesId: $supersedesId')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    missionId,
    occurrenceDate,
    timeZoneId,
    actualStart,
    actualEnd,
    reportedAt,
    basis,
    supersedesId,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is UserExecutionReportRow &&
          other.id == this.id &&
          other.missionId == this.missionId &&
          other.occurrenceDate == this.occurrenceDate &&
          other.timeZoneId == this.timeZoneId &&
          other.actualStart == this.actualStart &&
          other.actualEnd == this.actualEnd &&
          other.reportedAt == this.reportedAt &&
          other.basis == this.basis &&
          other.supersedesId == this.supersedesId);
}

class UserExecutionReportsCompanion
    extends UpdateCompanion<UserExecutionReportRow> {
  final Value<String> id;
  final Value<String> missionId;
  final Value<String> occurrenceDate;
  final Value<String> timeZoneId;
  final Value<int?> actualStart;
  final Value<int?> actualEnd;
  final Value<int> reportedAt;
  final Value<String> basis;
  final Value<String?> supersedesId;
  final Value<int> rowid;
  const UserExecutionReportsCompanion({
    this.id = const Value.absent(),
    this.missionId = const Value.absent(),
    this.occurrenceDate = const Value.absent(),
    this.timeZoneId = const Value.absent(),
    this.actualStart = const Value.absent(),
    this.actualEnd = const Value.absent(),
    this.reportedAt = const Value.absent(),
    this.basis = const Value.absent(),
    this.supersedesId = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  UserExecutionReportsCompanion.insert({
    required String id,
    required String missionId,
    required String occurrenceDate,
    required String timeZoneId,
    this.actualStart = const Value.absent(),
    this.actualEnd = const Value.absent(),
    required int reportedAt,
    required String basis,
    this.supersedesId = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       missionId = Value(missionId),
       occurrenceDate = Value(occurrenceDate),
       timeZoneId = Value(timeZoneId),
       reportedAt = Value(reportedAt),
       basis = Value(basis);
  static Insertable<UserExecutionReportRow> custom({
    Expression<String>? id,
    Expression<String>? missionId,
    Expression<String>? occurrenceDate,
    Expression<String>? timeZoneId,
    Expression<int>? actualStart,
    Expression<int>? actualEnd,
    Expression<int>? reportedAt,
    Expression<String>? basis,
    Expression<String>? supersedesId,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (missionId != null) 'mission_id': missionId,
      if (occurrenceDate != null) 'occurrence_date': occurrenceDate,
      if (timeZoneId != null) 'time_zone_id': timeZoneId,
      if (actualStart != null) 'actual_start': actualStart,
      if (actualEnd != null) 'actual_end': actualEnd,
      if (reportedAt != null) 'reported_at': reportedAt,
      if (basis != null) 'basis': basis,
      if (supersedesId != null) 'supersedes_id': supersedesId,
      if (rowid != null) 'rowid': rowid,
    });
  }

  UserExecutionReportsCompanion copyWith({
    Value<String>? id,
    Value<String>? missionId,
    Value<String>? occurrenceDate,
    Value<String>? timeZoneId,
    Value<int?>? actualStart,
    Value<int?>? actualEnd,
    Value<int>? reportedAt,
    Value<String>? basis,
    Value<String?>? supersedesId,
    Value<int>? rowid,
  }) {
    return UserExecutionReportsCompanion(
      id: id ?? this.id,
      missionId: missionId ?? this.missionId,
      occurrenceDate: occurrenceDate ?? this.occurrenceDate,
      timeZoneId: timeZoneId ?? this.timeZoneId,
      actualStart: actualStart ?? this.actualStart,
      actualEnd: actualEnd ?? this.actualEnd,
      reportedAt: reportedAt ?? this.reportedAt,
      basis: basis ?? this.basis,
      supersedesId: supersedesId ?? this.supersedesId,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (occurrenceDate.present) {
      map['occurrence_date'] = Variable<String>(occurrenceDate.value);
    }
    if (timeZoneId.present) {
      map['time_zone_id'] = Variable<String>(timeZoneId.value);
    }
    if (actualStart.present) {
      map['actual_start'] = Variable<int>(actualStart.value);
    }
    if (actualEnd.present) {
      map['actual_end'] = Variable<int>(actualEnd.value);
    }
    if (reportedAt.present) {
      map['reported_at'] = Variable<int>(reportedAt.value);
    }
    if (basis.present) {
      map['basis'] = Variable<String>(basis.value);
    }
    if (supersedesId.present) {
      map['supersedes_id'] = Variable<String>(supersedesId.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('UserExecutionReportsCompanion(')
          ..write('id: $id, ')
          ..write('missionId: $missionId, ')
          ..write('occurrenceDate: $occurrenceDate, ')
          ..write('timeZoneId: $timeZoneId, ')
          ..write('actualStart: $actualStart, ')
          ..write('actualEnd: $actualEnd, ')
          ..write('reportedAt: $reportedAt, ')
          ..write('basis: $basis, ')
          ..write('supersedesId: $supersedesId, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AnalysisJobsTable extends AnalysisJobs
    with TableInfo<$AnalysisJobsTable, AnalysisJobRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AnalysisJobsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _scopeMeta = const VerificationMeta('scope');
  @override
  late final GeneratedColumn<String> scope = GeneratedColumn<String>(
    'scope',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _targetIdMeta = const VerificationMeta(
    'targetId',
  );
  @override
  late final GeneratedColumn<String> targetId = GeneratedColumn<String>(
    'target_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceVersionMeta = const VerificationMeta(
    'sourceVersion',
  );
  @override
  late final GeneratedColumn<int> sourceVersion = GeneratedColumn<int>(
    'source_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('pending'),
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _availableAtMeta = const VerificationMeta(
    'availableAt',
  );
  @override
  late final GeneratedColumn<int> availableAt = GeneratedColumn<int>(
    'available_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _errorMeta = const VerificationMeta('error');
  @override
  late final GeneratedColumn<String> error = GeneratedColumn<String>(
    'error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _closingMeta = const VerificationMeta(
    'closing',
  );
  @override
  late final GeneratedColumn<bool> closing = GeneratedColumn<bool>(
    'closing',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("closing" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    scope,
    targetId,
    sourceVersion,
    status,
    attempts,
    availableAt,
    error,
    closing,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'analysis_jobs';
  @override
  VerificationContext validateIntegrity(
    Insertable<AnalysisJobRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeMeta);
    }
    if (data.containsKey('target_id')) {
      context.handle(
        _targetIdMeta,
        targetId.isAcceptableOrUnknown(data['target_id']!, _targetIdMeta),
      );
    } else if (isInserting) {
      context.missing(_targetIdMeta);
    }
    if (data.containsKey('source_version')) {
      context.handle(
        _sourceVersionMeta,
        sourceVersion.isAcceptableOrUnknown(
          data['source_version']!,
          _sourceVersionMeta,
        ),
      );
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('available_at')) {
      context.handle(
        _availableAtMeta,
        availableAt.isAcceptableOrUnknown(
          data['available_at']!,
          _availableAtMeta,
        ),
      );
    }
    if (data.containsKey('error')) {
      context.handle(
        _errorMeta,
        error.isAcceptableOrUnknown(data['error']!, _errorMeta),
      );
    }
    if (data.containsKey('closing')) {
      context.handle(
        _closingMeta,
        closing.isAcceptableOrUnknown(data['closing']!, _closingMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {scope, targetId};
  @override
  AnalysisJobRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AnalysisJobRow(
      scope: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope'],
      )!,
      targetId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}target_id'],
      )!,
      sourceVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_version'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      availableAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}available_at'],
      )!,
      error: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error'],
      ),
      closing: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}closing'],
      )!,
    );
  }

  @override
  $AnalysisJobsTable createAlias(String alias) {
    return $AnalysisJobsTable(attachedDatabase, alias);
  }
}

class AnalysisJobRow extends DataClass implements Insertable<AnalysisJobRow> {
  final String scope;
  final String targetId;
  final int sourceVersion;
  final String status;
  final int attempts;
  final int availableAt;
  final String? error;
  final bool closing;
  const AnalysisJobRow({
    required this.scope,
    required this.targetId,
    required this.sourceVersion,
    required this.status,
    required this.attempts,
    required this.availableAt,
    this.error,
    required this.closing,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['scope'] = Variable<String>(scope);
    map['target_id'] = Variable<String>(targetId);
    map['source_version'] = Variable<int>(sourceVersion);
    map['status'] = Variable<String>(status);
    map['attempts'] = Variable<int>(attempts);
    map['available_at'] = Variable<int>(availableAt);
    if (!nullToAbsent || error != null) {
      map['error'] = Variable<String>(error);
    }
    map['closing'] = Variable<bool>(closing);
    return map;
  }

  AnalysisJobsCompanion toCompanion(bool nullToAbsent) {
    return AnalysisJobsCompanion(
      scope: Value(scope),
      targetId: Value(targetId),
      sourceVersion: Value(sourceVersion),
      status: Value(status),
      attempts: Value(attempts),
      availableAt: Value(availableAt),
      error: error == null && nullToAbsent
          ? const Value.absent()
          : Value(error),
      closing: Value(closing),
    );
  }

  factory AnalysisJobRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AnalysisJobRow(
      scope: serializer.fromJson<String>(json['scope']),
      targetId: serializer.fromJson<String>(json['targetId']),
      sourceVersion: serializer.fromJson<int>(json['sourceVersion']),
      status: serializer.fromJson<String>(json['status']),
      attempts: serializer.fromJson<int>(json['attempts']),
      availableAt: serializer.fromJson<int>(json['availableAt']),
      error: serializer.fromJson<String?>(json['error']),
      closing: serializer.fromJson<bool>(json['closing']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'scope': serializer.toJson<String>(scope),
      'targetId': serializer.toJson<String>(targetId),
      'sourceVersion': serializer.toJson<int>(sourceVersion),
      'status': serializer.toJson<String>(status),
      'attempts': serializer.toJson<int>(attempts),
      'availableAt': serializer.toJson<int>(availableAt),
      'error': serializer.toJson<String?>(error),
      'closing': serializer.toJson<bool>(closing),
    };
  }

  AnalysisJobRow copyWith({
    String? scope,
    String? targetId,
    int? sourceVersion,
    String? status,
    int? attempts,
    int? availableAt,
    Value<String?> error = const Value.absent(),
    bool? closing,
  }) => AnalysisJobRow(
    scope: scope ?? this.scope,
    targetId: targetId ?? this.targetId,
    sourceVersion: sourceVersion ?? this.sourceVersion,
    status: status ?? this.status,
    attempts: attempts ?? this.attempts,
    availableAt: availableAt ?? this.availableAt,
    error: error.present ? error.value : this.error,
    closing: closing ?? this.closing,
  );
  AnalysisJobRow copyWithCompanion(AnalysisJobsCompanion data) {
    return AnalysisJobRow(
      scope: data.scope.present ? data.scope.value : this.scope,
      targetId: data.targetId.present ? data.targetId.value : this.targetId,
      sourceVersion: data.sourceVersion.present
          ? data.sourceVersion.value
          : this.sourceVersion,
      status: data.status.present ? data.status.value : this.status,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      availableAt: data.availableAt.present
          ? data.availableAt.value
          : this.availableAt,
      error: data.error.present ? data.error.value : this.error,
      closing: data.closing.present ? data.closing.value : this.closing,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AnalysisJobRow(')
          ..write('scope: $scope, ')
          ..write('targetId: $targetId, ')
          ..write('sourceVersion: $sourceVersion, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('availableAt: $availableAt, ')
          ..write('error: $error, ')
          ..write('closing: $closing')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    scope,
    targetId,
    sourceVersion,
    status,
    attempts,
    availableAt,
    error,
    closing,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AnalysisJobRow &&
          other.scope == this.scope &&
          other.targetId == this.targetId &&
          other.sourceVersion == this.sourceVersion &&
          other.status == this.status &&
          other.attempts == this.attempts &&
          other.availableAt == this.availableAt &&
          other.error == this.error &&
          other.closing == this.closing);
}

class AnalysisJobsCompanion extends UpdateCompanion<AnalysisJobRow> {
  final Value<String> scope;
  final Value<String> targetId;
  final Value<int> sourceVersion;
  final Value<String> status;
  final Value<int> attempts;
  final Value<int> availableAt;
  final Value<String?> error;
  final Value<bool> closing;
  final Value<int> rowid;
  const AnalysisJobsCompanion({
    this.scope = const Value.absent(),
    this.targetId = const Value.absent(),
    this.sourceVersion = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.availableAt = const Value.absent(),
    this.error = const Value.absent(),
    this.closing = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AnalysisJobsCompanion.insert({
    required String scope,
    required String targetId,
    this.sourceVersion = const Value.absent(),
    this.status = const Value.absent(),
    this.attempts = const Value.absent(),
    this.availableAt = const Value.absent(),
    this.error = const Value.absent(),
    this.closing = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : scope = Value(scope),
       targetId = Value(targetId);
  static Insertable<AnalysisJobRow> custom({
    Expression<String>? scope,
    Expression<String>? targetId,
    Expression<int>? sourceVersion,
    Expression<String>? status,
    Expression<int>? attempts,
    Expression<int>? availableAt,
    Expression<String>? error,
    Expression<bool>? closing,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (scope != null) 'scope': scope,
      if (targetId != null) 'target_id': targetId,
      if (sourceVersion != null) 'source_version': sourceVersion,
      if (status != null) 'status': status,
      if (attempts != null) 'attempts': attempts,
      if (availableAt != null) 'available_at': availableAt,
      if (error != null) 'error': error,
      if (closing != null) 'closing': closing,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AnalysisJobsCompanion copyWith({
    Value<String>? scope,
    Value<String>? targetId,
    Value<int>? sourceVersion,
    Value<String>? status,
    Value<int>? attempts,
    Value<int>? availableAt,
    Value<String?>? error,
    Value<bool>? closing,
    Value<int>? rowid,
  }) {
    return AnalysisJobsCompanion(
      scope: scope ?? this.scope,
      targetId: targetId ?? this.targetId,
      sourceVersion: sourceVersion ?? this.sourceVersion,
      status: status ?? this.status,
      attempts: attempts ?? this.attempts,
      availableAt: availableAt ?? this.availableAt,
      error: error ?? this.error,
      closing: closing ?? this.closing,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (scope.present) {
      map['scope'] = Variable<String>(scope.value);
    }
    if (targetId.present) {
      map['target_id'] = Variable<String>(targetId.value);
    }
    if (sourceVersion.present) {
      map['source_version'] = Variable<int>(sourceVersion.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (availableAt.present) {
      map['available_at'] = Variable<int>(availableAt.value);
    }
    if (error.present) {
      map['error'] = Variable<String>(error.value);
    }
    if (closing.present) {
      map['closing'] = Variable<bool>(closing.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AnalysisJobsCompanion(')
          ..write('scope: $scope, ')
          ..write('targetId: $targetId, ')
          ..write('sourceVersion: $sourceVersion, ')
          ..write('status: $status, ')
          ..write('attempts: $attempts, ')
          ..write('availableAt: $availableAt, ')
          ..write('error: $error, ')
          ..write('closing: $closing, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AnalysisVersionsTable extends AnalysisVersions
    with TableInfo<$AnalysisVersionsTable, AnalysisVersionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AnalysisVersionsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scopeMeta = const VerificationMeta('scope');
  @override
  late final GeneratedColumn<String> scope = GeneratedColumn<String>(
    'scope',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _targetIdMeta = const VerificationMeta(
    'targetId',
  );
  @override
  late final GeneratedColumn<String> targetId = GeneratedColumn<String>(
    'target_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceVersionMeta = const VerificationMeta(
    'sourceVersion',
  );
  @override
  late final GeneratedColumn<int> sourceVersion = GeneratedColumn<int>(
    'source_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMeta = const VerificationMeta(
    'content',
  );
  @override
  late final GeneratedColumn<String> content = GeneratedColumn<String>(
    'content',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourcesJsonMeta = const VerificationMeta(
    'sourcesJson',
  );
  @override
  late final GeneratedColumn<String> sourcesJson = GeneratedColumn<String>(
    'sources_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _coverageMeta = const VerificationMeta(
    'coverage',
  );
  @override
  late final GeneratedColumn<int> coverage = GeneratedColumn<int>(
    'coverage',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _structuredJsonMeta = const VerificationMeta(
    'structuredJson',
  );
  @override
  late final GeneratedColumn<String> structuredJson = GeneratedColumn<String>(
    'structured_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _closingMeta = const VerificationMeta(
    'closing',
  );
  @override
  late final GeneratedColumn<bool> closing = GeneratedColumn<bool>(
    'closing',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("closing" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    scope,
    targetId,
    sourceVersion,
    content,
    sourcesJson,
    coverage,
    structuredJson,
    createdAt,
    closing,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'analysis_versions';
  @override
  VerificationContext validateIntegrity(
    Insertable<AnalysisVersionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('scope')) {
      context.handle(
        _scopeMeta,
        scope.isAcceptableOrUnknown(data['scope']!, _scopeMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeMeta);
    }
    if (data.containsKey('target_id')) {
      context.handle(
        _targetIdMeta,
        targetId.isAcceptableOrUnknown(data['target_id']!, _targetIdMeta),
      );
    } else if (isInserting) {
      context.missing(_targetIdMeta);
    }
    if (data.containsKey('source_version')) {
      context.handle(
        _sourceVersionMeta,
        sourceVersion.isAcceptableOrUnknown(
          data['source_version']!,
          _sourceVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourceVersionMeta);
    }
    if (data.containsKey('content')) {
      context.handle(
        _contentMeta,
        content.isAcceptableOrUnknown(data['content']!, _contentMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMeta);
    }
    if (data.containsKey('sources_json')) {
      context.handle(
        _sourcesJsonMeta,
        sourcesJson.isAcceptableOrUnknown(
          data['sources_json']!,
          _sourcesJsonMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_sourcesJsonMeta);
    }
    if (data.containsKey('coverage')) {
      context.handle(
        _coverageMeta,
        coverage.isAcceptableOrUnknown(data['coverage']!, _coverageMeta),
      );
    } else if (isInserting) {
      context.missing(_coverageMeta);
    }
    if (data.containsKey('structured_json')) {
      context.handle(
        _structuredJsonMeta,
        structuredJson.isAcceptableOrUnknown(
          data['structured_json']!,
          _structuredJsonMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('closing')) {
      context.handle(
        _closingMeta,
        closing.isAcceptableOrUnknown(data['closing']!, _closingMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AnalysisVersionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AnalysisVersionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      scope: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope'],
      )!,
      targetId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}target_id'],
      )!,
      sourceVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}source_version'],
      )!,
      content: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content'],
      )!,
      sourcesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sources_json'],
      )!,
      coverage: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}coverage'],
      )!,
      structuredJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}structured_json'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      closing: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}closing'],
      )!,
    );
  }

  @override
  $AnalysisVersionsTable createAlias(String alias) {
    return $AnalysisVersionsTable(attachedDatabase, alias);
  }
}

class AnalysisVersionRow extends DataClass
    implements Insertable<AnalysisVersionRow> {
  final String id;
  final String scope;
  final String targetId;
  final int sourceVersion;
  final String content;
  final String sourcesJson;
  final int coverage;
  final String? structuredJson;
  final int createdAt;
  final bool closing;
  const AnalysisVersionRow({
    required this.id,
    required this.scope,
    required this.targetId,
    required this.sourceVersion,
    required this.content,
    required this.sourcesJson,
    required this.coverage,
    this.structuredJson,
    required this.createdAt,
    required this.closing,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['scope'] = Variable<String>(scope);
    map['target_id'] = Variable<String>(targetId);
    map['source_version'] = Variable<int>(sourceVersion);
    map['content'] = Variable<String>(content);
    map['sources_json'] = Variable<String>(sourcesJson);
    map['coverage'] = Variable<int>(coverage);
    if (!nullToAbsent || structuredJson != null) {
      map['structured_json'] = Variable<String>(structuredJson);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['closing'] = Variable<bool>(closing);
    return map;
  }

  AnalysisVersionsCompanion toCompanion(bool nullToAbsent) {
    return AnalysisVersionsCompanion(
      id: Value(id),
      scope: Value(scope),
      targetId: Value(targetId),
      sourceVersion: Value(sourceVersion),
      content: Value(content),
      sourcesJson: Value(sourcesJson),
      coverage: Value(coverage),
      structuredJson: structuredJson == null && nullToAbsent
          ? const Value.absent()
          : Value(structuredJson),
      createdAt: Value(createdAt),
      closing: Value(closing),
    );
  }

  factory AnalysisVersionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AnalysisVersionRow(
      id: serializer.fromJson<String>(json['id']),
      scope: serializer.fromJson<String>(json['scope']),
      targetId: serializer.fromJson<String>(json['targetId']),
      sourceVersion: serializer.fromJson<int>(json['sourceVersion']),
      content: serializer.fromJson<String>(json['content']),
      sourcesJson: serializer.fromJson<String>(json['sourcesJson']),
      coverage: serializer.fromJson<int>(json['coverage']),
      structuredJson: serializer.fromJson<String?>(json['structuredJson']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      closing: serializer.fromJson<bool>(json['closing']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'scope': serializer.toJson<String>(scope),
      'targetId': serializer.toJson<String>(targetId),
      'sourceVersion': serializer.toJson<int>(sourceVersion),
      'content': serializer.toJson<String>(content),
      'sourcesJson': serializer.toJson<String>(sourcesJson),
      'coverage': serializer.toJson<int>(coverage),
      'structuredJson': serializer.toJson<String?>(structuredJson),
      'createdAt': serializer.toJson<int>(createdAt),
      'closing': serializer.toJson<bool>(closing),
    };
  }

  AnalysisVersionRow copyWith({
    String? id,
    String? scope,
    String? targetId,
    int? sourceVersion,
    String? content,
    String? sourcesJson,
    int? coverage,
    Value<String?> structuredJson = const Value.absent(),
    int? createdAt,
    bool? closing,
  }) => AnalysisVersionRow(
    id: id ?? this.id,
    scope: scope ?? this.scope,
    targetId: targetId ?? this.targetId,
    sourceVersion: sourceVersion ?? this.sourceVersion,
    content: content ?? this.content,
    sourcesJson: sourcesJson ?? this.sourcesJson,
    coverage: coverage ?? this.coverage,
    structuredJson: structuredJson.present
        ? structuredJson.value
        : this.structuredJson,
    createdAt: createdAt ?? this.createdAt,
    closing: closing ?? this.closing,
  );
  AnalysisVersionRow copyWithCompanion(AnalysisVersionsCompanion data) {
    return AnalysisVersionRow(
      id: data.id.present ? data.id.value : this.id,
      scope: data.scope.present ? data.scope.value : this.scope,
      targetId: data.targetId.present ? data.targetId.value : this.targetId,
      sourceVersion: data.sourceVersion.present
          ? data.sourceVersion.value
          : this.sourceVersion,
      content: data.content.present ? data.content.value : this.content,
      sourcesJson: data.sourcesJson.present
          ? data.sourcesJson.value
          : this.sourcesJson,
      coverage: data.coverage.present ? data.coverage.value : this.coverage,
      structuredJson: data.structuredJson.present
          ? data.structuredJson.value
          : this.structuredJson,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      closing: data.closing.present ? data.closing.value : this.closing,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AnalysisVersionRow(')
          ..write('id: $id, ')
          ..write('scope: $scope, ')
          ..write('targetId: $targetId, ')
          ..write('sourceVersion: $sourceVersion, ')
          ..write('content: $content, ')
          ..write('sourcesJson: $sourcesJson, ')
          ..write('coverage: $coverage, ')
          ..write('structuredJson: $structuredJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('closing: $closing')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    scope,
    targetId,
    sourceVersion,
    content,
    sourcesJson,
    coverage,
    structuredJson,
    createdAt,
    closing,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AnalysisVersionRow &&
          other.id == this.id &&
          other.scope == this.scope &&
          other.targetId == this.targetId &&
          other.sourceVersion == this.sourceVersion &&
          other.content == this.content &&
          other.sourcesJson == this.sourcesJson &&
          other.coverage == this.coverage &&
          other.structuredJson == this.structuredJson &&
          other.createdAt == this.createdAt &&
          other.closing == this.closing);
}

class AnalysisVersionsCompanion extends UpdateCompanion<AnalysisVersionRow> {
  final Value<String> id;
  final Value<String> scope;
  final Value<String> targetId;
  final Value<int> sourceVersion;
  final Value<String> content;
  final Value<String> sourcesJson;
  final Value<int> coverage;
  final Value<String?> structuredJson;
  final Value<int> createdAt;
  final Value<bool> closing;
  final Value<int> rowid;
  const AnalysisVersionsCompanion({
    this.id = const Value.absent(),
    this.scope = const Value.absent(),
    this.targetId = const Value.absent(),
    this.sourceVersion = const Value.absent(),
    this.content = const Value.absent(),
    this.sourcesJson = const Value.absent(),
    this.coverage = const Value.absent(),
    this.structuredJson = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.closing = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AnalysisVersionsCompanion.insert({
    required String id,
    required String scope,
    required String targetId,
    required int sourceVersion,
    required String content,
    required String sourcesJson,
    required int coverage,
    this.structuredJson = const Value.absent(),
    required int createdAt,
    this.closing = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       scope = Value(scope),
       targetId = Value(targetId),
       sourceVersion = Value(sourceVersion),
       content = Value(content),
       sourcesJson = Value(sourcesJson),
       coverage = Value(coverage),
       createdAt = Value(createdAt);
  static Insertable<AnalysisVersionRow> custom({
    Expression<String>? id,
    Expression<String>? scope,
    Expression<String>? targetId,
    Expression<int>? sourceVersion,
    Expression<String>? content,
    Expression<String>? sourcesJson,
    Expression<int>? coverage,
    Expression<String>? structuredJson,
    Expression<int>? createdAt,
    Expression<bool>? closing,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (scope != null) 'scope': scope,
      if (targetId != null) 'target_id': targetId,
      if (sourceVersion != null) 'source_version': sourceVersion,
      if (content != null) 'content': content,
      if (sourcesJson != null) 'sources_json': sourcesJson,
      if (coverage != null) 'coverage': coverage,
      if (structuredJson != null) 'structured_json': structuredJson,
      if (createdAt != null) 'created_at': createdAt,
      if (closing != null) 'closing': closing,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AnalysisVersionsCompanion copyWith({
    Value<String>? id,
    Value<String>? scope,
    Value<String>? targetId,
    Value<int>? sourceVersion,
    Value<String>? content,
    Value<String>? sourcesJson,
    Value<int>? coverage,
    Value<String?>? structuredJson,
    Value<int>? createdAt,
    Value<bool>? closing,
    Value<int>? rowid,
  }) {
    return AnalysisVersionsCompanion(
      id: id ?? this.id,
      scope: scope ?? this.scope,
      targetId: targetId ?? this.targetId,
      sourceVersion: sourceVersion ?? this.sourceVersion,
      content: content ?? this.content,
      sourcesJson: sourcesJson ?? this.sourcesJson,
      coverage: coverage ?? this.coverage,
      structuredJson: structuredJson ?? this.structuredJson,
      createdAt: createdAt ?? this.createdAt,
      closing: closing ?? this.closing,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (scope.present) {
      map['scope'] = Variable<String>(scope.value);
    }
    if (targetId.present) {
      map['target_id'] = Variable<String>(targetId.value);
    }
    if (sourceVersion.present) {
      map['source_version'] = Variable<int>(sourceVersion.value);
    }
    if (content.present) {
      map['content'] = Variable<String>(content.value);
    }
    if (sourcesJson.present) {
      map['sources_json'] = Variable<String>(sourcesJson.value);
    }
    if (coverage.present) {
      map['coverage'] = Variable<int>(coverage.value);
    }
    if (structuredJson.present) {
      map['structured_json'] = Variable<String>(structuredJson.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (closing.present) {
      map['closing'] = Variable<bool>(closing.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AnalysisVersionsCompanion(')
          ..write('id: $id, ')
          ..write('scope: $scope, ')
          ..write('targetId: $targetId, ')
          ..write('sourceVersion: $sourceVersion, ')
          ..write('content: $content, ')
          ..write('sourcesJson: $sourcesJson, ')
          ..write('coverage: $coverage, ')
          ..write('structuredJson: $structuredJson, ')
          ..write('createdAt: $createdAt, ')
          ..write('closing: $closing, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AssistantNotesTable extends AssistantNotes
    with TableInfo<$AssistantNotesTable, AssistantNoteRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AssistantNotesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scopeKindMeta = const VerificationMeta(
    'scopeKind',
  );
  @override
  late final GeneratedColumn<String> scopeKind = GeneratedColumn<String>(
    'scope_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (scope_kind IN (\'personal\', \'goal\'))',
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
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
  static const VerificationMeta _normalizedTitleMeta = const VerificationMeta(
    'normalizedTitle',
  );
  @override
  late final GeneratedColumn<String> normalizedTitle = GeneratedColumn<String>(
    'normalized_title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleHashMeta = const VerificationMeta(
    'titleHash',
  );
  @override
  late final GeneratedColumn<String> titleHash = GeneratedColumn<String>(
    'title_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMdMeta = const VerificationMeta(
    'contentMd',
  );
  @override
  late final GeneratedColumn<String> contentMd = GeneratedColumn<String>(
    'content_md',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _originMeta = const VerificationMeta('origin');
  @override
  late final GeneratedColumn<String> origin = GeneratedColumn<String>(
    'origin',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (origin IN (\'user_stated\', \'user_manual\', \'ai_observed\'))',
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _sourceRefsJsonMeta = const VerificationMeta(
    'sourceRefsJson',
  );
  @override
  late final GeneratedColumn<String> sourceRefsJson = GeneratedColumn<String>(
    'source_refs_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _expiresAtMeta = const VerificationMeta(
    'expiresAt',
  );
  @override
  late final GeneratedColumn<int> expiresAt = GeneratedColumn<int>(
    'expires_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _forgottenMeta = const VerificationMeta(
    'forgotten',
  );
  @override
  late final GeneratedColumn<bool> forgotten = GeneratedColumn<bool>(
    'forgotten',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("forgotten" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _forgottenAtMeta = const VerificationMeta(
    'forgottenAt',
  );
  @override
  late final GeneratedColumn<int> forgottenAt = GeneratedColumn<int>(
    'forgotten_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    scopeKind,
    goalId,
    title,
    normalizedTitle,
    titleHash,
    contentMd,
    origin,
    revision,
    sourceRefsJson,
    expiresAt,
    forgotten,
    forgottenAt,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'assistant_notes';
  @override
  VerificationContext validateIntegrity(
    Insertable<AssistantNoteRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('scope_kind')) {
      context.handle(
        _scopeKindMeta,
        scopeKind.isAcceptableOrUnknown(data['scope_kind']!, _scopeKindMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeKindMeta);
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('normalized_title')) {
      context.handle(
        _normalizedTitleMeta,
        normalizedTitle.isAcceptableOrUnknown(
          data['normalized_title']!,
          _normalizedTitleMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_normalizedTitleMeta);
    }
    if (data.containsKey('title_hash')) {
      context.handle(
        _titleHashMeta,
        titleHash.isAcceptableOrUnknown(data['title_hash']!, _titleHashMeta),
      );
    } else if (isInserting) {
      context.missing(_titleHashMeta);
    }
    if (data.containsKey('content_md')) {
      context.handle(
        _contentMdMeta,
        contentMd.isAcceptableOrUnknown(data['content_md']!, _contentMdMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMdMeta);
    }
    if (data.containsKey('origin')) {
      context.handle(
        _originMeta,
        origin.isAcceptableOrUnknown(data['origin']!, _originMeta),
      );
    } else if (isInserting) {
      context.missing(_originMeta);
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('source_refs_json')) {
      context.handle(
        _sourceRefsJsonMeta,
        sourceRefsJson.isAcceptableOrUnknown(
          data['source_refs_json']!,
          _sourceRefsJsonMeta,
        ),
      );
    }
    if (data.containsKey('expires_at')) {
      context.handle(
        _expiresAtMeta,
        expiresAt.isAcceptableOrUnknown(data['expires_at']!, _expiresAtMeta),
      );
    }
    if (data.containsKey('forgotten')) {
      context.handle(
        _forgottenMeta,
        forgotten.isAcceptableOrUnknown(data['forgotten']!, _forgottenMeta),
      );
    }
    if (data.containsKey('forgotten_at')) {
      context.handle(
        _forgottenAtMeta,
        forgottenAt.isAcceptableOrUnknown(
          data['forgotten_at']!,
          _forgottenAtMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AssistantNoteRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AssistantNoteRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      scopeKind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope_kind'],
      )!,
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      normalizedTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}normalized_title'],
      )!,
      titleHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title_hash'],
      )!,
      contentMd: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content_md'],
      )!,
      origin: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}origin'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      sourceRefsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_refs_json'],
      )!,
      expiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}expires_at'],
      ),
      forgotten: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}forgotten'],
      )!,
      forgottenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}forgotten_at'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $AssistantNotesTable createAlias(String alias) {
    return $AssistantNotesTable(attachedDatabase, alias);
  }
}

class AssistantNoteRow extends DataClass
    implements Insertable<AssistantNoteRow> {
  final String id;
  final String scopeKind;
  final String? goalId;
  final String title;
  final String normalizedTitle;
  final String titleHash;
  final String contentMd;
  final String origin;
  final int revision;
  final String sourceRefsJson;
  final int? expiresAt;
  final bool forgotten;
  final int? forgottenAt;
  final int createdAt;
  final int updatedAt;
  const AssistantNoteRow({
    required this.id,
    required this.scopeKind,
    this.goalId,
    required this.title,
    required this.normalizedTitle,
    required this.titleHash,
    required this.contentMd,
    required this.origin,
    required this.revision,
    required this.sourceRefsJson,
    this.expiresAt,
    required this.forgotten,
    this.forgottenAt,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['scope_kind'] = Variable<String>(scopeKind);
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    map['title'] = Variable<String>(title);
    map['normalized_title'] = Variable<String>(normalizedTitle);
    map['title_hash'] = Variable<String>(titleHash);
    map['content_md'] = Variable<String>(contentMd);
    map['origin'] = Variable<String>(origin);
    map['revision'] = Variable<int>(revision);
    map['source_refs_json'] = Variable<String>(sourceRefsJson);
    if (!nullToAbsent || expiresAt != null) {
      map['expires_at'] = Variable<int>(expiresAt);
    }
    map['forgotten'] = Variable<bool>(forgotten);
    if (!nullToAbsent || forgottenAt != null) {
      map['forgotten_at'] = Variable<int>(forgottenAt);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  AssistantNotesCompanion toCompanion(bool nullToAbsent) {
    return AssistantNotesCompanion(
      id: Value(id),
      scopeKind: Value(scopeKind),
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      title: Value(title),
      normalizedTitle: Value(normalizedTitle),
      titleHash: Value(titleHash),
      contentMd: Value(contentMd),
      origin: Value(origin),
      revision: Value(revision),
      sourceRefsJson: Value(sourceRefsJson),
      expiresAt: expiresAt == null && nullToAbsent
          ? const Value.absent()
          : Value(expiresAt),
      forgotten: Value(forgotten),
      forgottenAt: forgottenAt == null && nullToAbsent
          ? const Value.absent()
          : Value(forgottenAt),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory AssistantNoteRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AssistantNoteRow(
      id: serializer.fromJson<String>(json['id']),
      scopeKind: serializer.fromJson<String>(json['scopeKind']),
      goalId: serializer.fromJson<String?>(json['goalId']),
      title: serializer.fromJson<String>(json['title']),
      normalizedTitle: serializer.fromJson<String>(json['normalizedTitle']),
      titleHash: serializer.fromJson<String>(json['titleHash']),
      contentMd: serializer.fromJson<String>(json['contentMd']),
      origin: serializer.fromJson<String>(json['origin']),
      revision: serializer.fromJson<int>(json['revision']),
      sourceRefsJson: serializer.fromJson<String>(json['sourceRefsJson']),
      expiresAt: serializer.fromJson<int?>(json['expiresAt']),
      forgotten: serializer.fromJson<bool>(json['forgotten']),
      forgottenAt: serializer.fromJson<int?>(json['forgottenAt']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'scopeKind': serializer.toJson<String>(scopeKind),
      'goalId': serializer.toJson<String?>(goalId),
      'title': serializer.toJson<String>(title),
      'normalizedTitle': serializer.toJson<String>(normalizedTitle),
      'titleHash': serializer.toJson<String>(titleHash),
      'contentMd': serializer.toJson<String>(contentMd),
      'origin': serializer.toJson<String>(origin),
      'revision': serializer.toJson<int>(revision),
      'sourceRefsJson': serializer.toJson<String>(sourceRefsJson),
      'expiresAt': serializer.toJson<int?>(expiresAt),
      'forgotten': serializer.toJson<bool>(forgotten),
      'forgottenAt': serializer.toJson<int?>(forgottenAt),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  AssistantNoteRow copyWith({
    String? id,
    String? scopeKind,
    Value<String?> goalId = const Value.absent(),
    String? title,
    String? normalizedTitle,
    String? titleHash,
    String? contentMd,
    String? origin,
    int? revision,
    String? sourceRefsJson,
    Value<int?> expiresAt = const Value.absent(),
    bool? forgotten,
    Value<int?> forgottenAt = const Value.absent(),
    int? createdAt,
    int? updatedAt,
  }) => AssistantNoteRow(
    id: id ?? this.id,
    scopeKind: scopeKind ?? this.scopeKind,
    goalId: goalId.present ? goalId.value : this.goalId,
    title: title ?? this.title,
    normalizedTitle: normalizedTitle ?? this.normalizedTitle,
    titleHash: titleHash ?? this.titleHash,
    contentMd: contentMd ?? this.contentMd,
    origin: origin ?? this.origin,
    revision: revision ?? this.revision,
    sourceRefsJson: sourceRefsJson ?? this.sourceRefsJson,
    expiresAt: expiresAt.present ? expiresAt.value : this.expiresAt,
    forgotten: forgotten ?? this.forgotten,
    forgottenAt: forgottenAt.present ? forgottenAt.value : this.forgottenAt,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AssistantNoteRow copyWithCompanion(AssistantNotesCompanion data) {
    return AssistantNoteRow(
      id: data.id.present ? data.id.value : this.id,
      scopeKind: data.scopeKind.present ? data.scopeKind.value : this.scopeKind,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      title: data.title.present ? data.title.value : this.title,
      normalizedTitle: data.normalizedTitle.present
          ? data.normalizedTitle.value
          : this.normalizedTitle,
      titleHash: data.titleHash.present ? data.titleHash.value : this.titleHash,
      contentMd: data.contentMd.present ? data.contentMd.value : this.contentMd,
      origin: data.origin.present ? data.origin.value : this.origin,
      revision: data.revision.present ? data.revision.value : this.revision,
      sourceRefsJson: data.sourceRefsJson.present
          ? data.sourceRefsJson.value
          : this.sourceRefsJson,
      expiresAt: data.expiresAt.present ? data.expiresAt.value : this.expiresAt,
      forgotten: data.forgotten.present ? data.forgotten.value : this.forgotten,
      forgottenAt: data.forgottenAt.present
          ? data.forgottenAt.value
          : this.forgottenAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AssistantNoteRow(')
          ..write('id: $id, ')
          ..write('scopeKind: $scopeKind, ')
          ..write('goalId: $goalId, ')
          ..write('title: $title, ')
          ..write('normalizedTitle: $normalizedTitle, ')
          ..write('titleHash: $titleHash, ')
          ..write('contentMd: $contentMd, ')
          ..write('origin: $origin, ')
          ..write('revision: $revision, ')
          ..write('sourceRefsJson: $sourceRefsJson, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('forgotten: $forgotten, ')
          ..write('forgottenAt: $forgottenAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    scopeKind,
    goalId,
    title,
    normalizedTitle,
    titleHash,
    contentMd,
    origin,
    revision,
    sourceRefsJson,
    expiresAt,
    forgotten,
    forgottenAt,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AssistantNoteRow &&
          other.id == this.id &&
          other.scopeKind == this.scopeKind &&
          other.goalId == this.goalId &&
          other.title == this.title &&
          other.normalizedTitle == this.normalizedTitle &&
          other.titleHash == this.titleHash &&
          other.contentMd == this.contentMd &&
          other.origin == this.origin &&
          other.revision == this.revision &&
          other.sourceRefsJson == this.sourceRefsJson &&
          other.expiresAt == this.expiresAt &&
          other.forgotten == this.forgotten &&
          other.forgottenAt == this.forgottenAt &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class AssistantNotesCompanion extends UpdateCompanion<AssistantNoteRow> {
  final Value<String> id;
  final Value<String> scopeKind;
  final Value<String?> goalId;
  final Value<String> title;
  final Value<String> normalizedTitle;
  final Value<String> titleHash;
  final Value<String> contentMd;
  final Value<String> origin;
  final Value<int> revision;
  final Value<String> sourceRefsJson;
  final Value<int?> expiresAt;
  final Value<bool> forgotten;
  final Value<int?> forgottenAt;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const AssistantNotesCompanion({
    this.id = const Value.absent(),
    this.scopeKind = const Value.absent(),
    this.goalId = const Value.absent(),
    this.title = const Value.absent(),
    this.normalizedTitle = const Value.absent(),
    this.titleHash = const Value.absent(),
    this.contentMd = const Value.absent(),
    this.origin = const Value.absent(),
    this.revision = const Value.absent(),
    this.sourceRefsJson = const Value.absent(),
    this.expiresAt = const Value.absent(),
    this.forgotten = const Value.absent(),
    this.forgottenAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AssistantNotesCompanion.insert({
    required String id,
    required String scopeKind,
    this.goalId = const Value.absent(),
    required String title,
    required String normalizedTitle,
    required String titleHash,
    required String contentMd,
    required String origin,
    this.revision = const Value.absent(),
    this.sourceRefsJson = const Value.absent(),
    this.expiresAt = const Value.absent(),
    this.forgotten = const Value.absent(),
    this.forgottenAt = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       scopeKind = Value(scopeKind),
       title = Value(title),
       normalizedTitle = Value(normalizedTitle),
       titleHash = Value(titleHash),
       contentMd = Value(contentMd),
       origin = Value(origin),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<AssistantNoteRow> custom({
    Expression<String>? id,
    Expression<String>? scopeKind,
    Expression<String>? goalId,
    Expression<String>? title,
    Expression<String>? normalizedTitle,
    Expression<String>? titleHash,
    Expression<String>? contentMd,
    Expression<String>? origin,
    Expression<int>? revision,
    Expression<String>? sourceRefsJson,
    Expression<int>? expiresAt,
    Expression<bool>? forgotten,
    Expression<int>? forgottenAt,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (scopeKind != null) 'scope_kind': scopeKind,
      if (goalId != null) 'goal_id': goalId,
      if (title != null) 'title': title,
      if (normalizedTitle != null) 'normalized_title': normalizedTitle,
      if (titleHash != null) 'title_hash': titleHash,
      if (contentMd != null) 'content_md': contentMd,
      if (origin != null) 'origin': origin,
      if (revision != null) 'revision': revision,
      if (sourceRefsJson != null) 'source_refs_json': sourceRefsJson,
      if (expiresAt != null) 'expires_at': expiresAt,
      if (forgotten != null) 'forgotten': forgotten,
      if (forgottenAt != null) 'forgotten_at': forgottenAt,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AssistantNotesCompanion copyWith({
    Value<String>? id,
    Value<String>? scopeKind,
    Value<String?>? goalId,
    Value<String>? title,
    Value<String>? normalizedTitle,
    Value<String>? titleHash,
    Value<String>? contentMd,
    Value<String>? origin,
    Value<int>? revision,
    Value<String>? sourceRefsJson,
    Value<int?>? expiresAt,
    Value<bool>? forgotten,
    Value<int?>? forgottenAt,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return AssistantNotesCompanion(
      id: id ?? this.id,
      scopeKind: scopeKind ?? this.scopeKind,
      goalId: goalId ?? this.goalId,
      title: title ?? this.title,
      normalizedTitle: normalizedTitle ?? this.normalizedTitle,
      titleHash: titleHash ?? this.titleHash,
      contentMd: contentMd ?? this.contentMd,
      origin: origin ?? this.origin,
      revision: revision ?? this.revision,
      sourceRefsJson: sourceRefsJson ?? this.sourceRefsJson,
      expiresAt: expiresAt ?? this.expiresAt,
      forgotten: forgotten ?? this.forgotten,
      forgottenAt: forgottenAt ?? this.forgottenAt,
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
    if (scopeKind.present) {
      map['scope_kind'] = Variable<String>(scopeKind.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (normalizedTitle.present) {
      map['normalized_title'] = Variable<String>(normalizedTitle.value);
    }
    if (titleHash.present) {
      map['title_hash'] = Variable<String>(titleHash.value);
    }
    if (contentMd.present) {
      map['content_md'] = Variable<String>(contentMd.value);
    }
    if (origin.present) {
      map['origin'] = Variable<String>(origin.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (sourceRefsJson.present) {
      map['source_refs_json'] = Variable<String>(sourceRefsJson.value);
    }
    if (expiresAt.present) {
      map['expires_at'] = Variable<int>(expiresAt.value);
    }
    if (forgotten.present) {
      map['forgotten'] = Variable<bool>(forgotten.value);
    }
    if (forgottenAt.present) {
      map['forgotten_at'] = Variable<int>(forgottenAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AssistantNotesCompanion(')
          ..write('id: $id, ')
          ..write('scopeKind: $scopeKind, ')
          ..write('goalId: $goalId, ')
          ..write('title: $title, ')
          ..write('normalizedTitle: $normalizedTitle, ')
          ..write('titleHash: $titleHash, ')
          ..write('contentMd: $contentMd, ')
          ..write('origin: $origin, ')
          ..write('revision: $revision, ')
          ..write('sourceRefsJson: $sourceRefsJson, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('forgotten: $forgotten, ')
          ..write('forgottenAt: $forgottenAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AssistantSkillsTable extends AssistantSkills
    with TableInfo<$AssistantSkillsTable, AssistantSkillRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AssistantSkillsTable(this.attachedDatabase, [this._alias]);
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
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _normalizedNameMeta = const VerificationMeta(
    'normalizedName',
  );
  @override
  late final GeneratedColumn<String> normalizedName = GeneratedColumn<String>(
    'normalized_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _nameHashMeta = const VerificationMeta(
    'nameHash',
  );
  @override
  late final GeneratedColumn<String> nameHash = GeneratedColumn<String>(
    'name_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _descriptionMeta = const VerificationMeta(
    'description',
  );
  @override
  late final GeneratedColumn<String> description = GeneratedColumn<String>(
    'description',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentMdMeta = const VerificationMeta(
    'contentMd',
  );
  @override
  late final GeneratedColumn<String> contentMd = GeneratedColumn<String>(
    'content_md',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _contentHashMeta = const VerificationMeta(
    'contentHash',
  );
  @override
  late final GeneratedColumn<String> contentHash = GeneratedColumn<String>(
    'content_hash',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _scopeKindMeta = const VerificationMeta(
    'scopeKind',
  );
  @override
  late final GeneratedColumn<String> scopeKind = GeneratedColumn<String>(
    'scope_kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (scope_kind IN (\'personal\', \'goal\'))',
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
  );
  static const VerificationMeta _ownershipMeta = const VerificationMeta(
    'ownership',
  );
  @override
  late final GeneratedColumn<String> ownership = GeneratedColumn<String>(
    'ownership',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints: 'NOT NULL CHECK (ownership IN (\'ai\', \'user\'))',
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    $customConstraints:
        'NOT NULL CHECK (status IN (\'trial\', \'active\', \'disabled\', \'deleted\'))',
  );
  static const VerificationMeta _lockedMeta = const VerificationMeta('locked');
  @override
  late final GeneratedColumn<bool> locked = GeneratedColumn<bool>(
    'locked',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("locked" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _revisionMeta = const VerificationMeta(
    'revision',
  );
  @override
  late final GeneratedColumn<int> revision = GeneratedColumn<int>(
    'revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(1),
  );
  static const VerificationMeta _previousVersionJsonMeta =
      const VerificationMeta('previousVersionJson');
  @override
  late final GeneratedColumn<String> previousVersionJson =
      GeneratedColumn<String>(
        'previous_version_json',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _pendingSuggestionJsonMeta =
      const VerificationMeta('pendingSuggestionJson');
  @override
  late final GeneratedColumn<String> pendingSuggestionJson =
      GeneratedColumn<String>(
        'pending_suggestion_json',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _evidenceRefsJsonMeta = const VerificationMeta(
    'evidenceRefsJson',
  );
  @override
  late final GeneratedColumn<String> evidenceRefsJson = GeneratedColumn<String>(
    'evidence_refs_json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('[]'),
  );
  static const VerificationMeta _expectedOutcomeMeta = const VerificationMeta(
    'expectedOutcome',
  );
  @override
  late final GeneratedColumn<String> expectedOutcome = GeneratedColumn<String>(
    'expected_outcome',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    name,
    normalizedName,
    nameHash,
    description,
    contentMd,
    contentHash,
    scopeKind,
    goalId,
    ownership,
    status,
    locked,
    revision,
    previousVersionJson,
    pendingSuggestionJson,
    evidenceRefsJson,
    expectedOutcome,
    createdAt,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'assistant_skills';
  @override
  VerificationContext validateIntegrity(
    Insertable<AssistantSkillRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    if (data.containsKey('normalized_name')) {
      context.handle(
        _normalizedNameMeta,
        normalizedName.isAcceptableOrUnknown(
          data['normalized_name']!,
          _normalizedNameMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_normalizedNameMeta);
    }
    if (data.containsKey('name_hash')) {
      context.handle(
        _nameHashMeta,
        nameHash.isAcceptableOrUnknown(data['name_hash']!, _nameHashMeta),
      );
    } else if (isInserting) {
      context.missing(_nameHashMeta);
    }
    if (data.containsKey('description')) {
      context.handle(
        _descriptionMeta,
        description.isAcceptableOrUnknown(
          data['description']!,
          _descriptionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_descriptionMeta);
    }
    if (data.containsKey('content_md')) {
      context.handle(
        _contentMdMeta,
        contentMd.isAcceptableOrUnknown(data['content_md']!, _contentMdMeta),
      );
    } else if (isInserting) {
      context.missing(_contentMdMeta);
    }
    if (data.containsKey('content_hash')) {
      context.handle(
        _contentHashMeta,
        contentHash.isAcceptableOrUnknown(
          data['content_hash']!,
          _contentHashMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_contentHashMeta);
    }
    if (data.containsKey('scope_kind')) {
      context.handle(
        _scopeKindMeta,
        scopeKind.isAcceptableOrUnknown(data['scope_kind']!, _scopeKindMeta),
      );
    } else if (isInserting) {
      context.missing(_scopeKindMeta);
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('ownership')) {
      context.handle(
        _ownershipMeta,
        ownership.isAcceptableOrUnknown(data['ownership']!, _ownershipMeta),
      );
    } else if (isInserting) {
      context.missing(_ownershipMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('locked')) {
      context.handle(
        _lockedMeta,
        locked.isAcceptableOrUnknown(data['locked']!, _lockedMeta),
      );
    }
    if (data.containsKey('revision')) {
      context.handle(
        _revisionMeta,
        revision.isAcceptableOrUnknown(data['revision']!, _revisionMeta),
      );
    }
    if (data.containsKey('previous_version_json')) {
      context.handle(
        _previousVersionJsonMeta,
        previousVersionJson.isAcceptableOrUnknown(
          data['previous_version_json']!,
          _previousVersionJsonMeta,
        ),
      );
    }
    if (data.containsKey('pending_suggestion_json')) {
      context.handle(
        _pendingSuggestionJsonMeta,
        pendingSuggestionJson.isAcceptableOrUnknown(
          data['pending_suggestion_json']!,
          _pendingSuggestionJsonMeta,
        ),
      );
    }
    if (data.containsKey('evidence_refs_json')) {
      context.handle(
        _evidenceRefsJsonMeta,
        evidenceRefsJson.isAcceptableOrUnknown(
          data['evidence_refs_json']!,
          _evidenceRefsJsonMeta,
        ),
      );
    }
    if (data.containsKey('expected_outcome')) {
      context.handle(
        _expectedOutcomeMeta,
        expectedOutcome.isAcceptableOrUnknown(
          data['expected_outcome']!,
          _expectedOutcomeMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AssistantSkillRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AssistantSkillRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
      normalizedName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}normalized_name'],
      )!,
      nameHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name_hash'],
      )!,
      description: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}description'],
      )!,
      contentMd: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content_md'],
      )!,
      contentHash: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}content_hash'],
      )!,
      scopeKind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}scope_kind'],
      )!,
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      ownership: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}ownership'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      locked: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}locked'],
      )!,
      revision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}revision'],
      )!,
      previousVersionJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}previous_version_json'],
      ),
      pendingSuggestionJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}pending_suggestion_json'],
      ),
      evidenceRefsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}evidence_refs_json'],
      )!,
      expectedOutcome: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}expected_outcome'],
      ),
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $AssistantSkillsTable createAlias(String alias) {
    return $AssistantSkillsTable(attachedDatabase, alias);
  }
}

class AssistantSkillRow extends DataClass
    implements Insertable<AssistantSkillRow> {
  final String id;
  final String name;
  final String normalizedName;
  final String nameHash;
  final String description;
  final String contentMd;
  final String contentHash;
  final String scopeKind;
  final String? goalId;
  final String ownership;
  final String status;
  final bool locked;
  final int revision;
  final String? previousVersionJson;
  final String? pendingSuggestionJson;
  final String evidenceRefsJson;
  final String? expectedOutcome;
  final int createdAt;
  final int updatedAt;
  const AssistantSkillRow({
    required this.id,
    required this.name,
    required this.normalizedName,
    required this.nameHash,
    required this.description,
    required this.contentMd,
    required this.contentHash,
    required this.scopeKind,
    this.goalId,
    required this.ownership,
    required this.status,
    required this.locked,
    required this.revision,
    this.previousVersionJson,
    this.pendingSuggestionJson,
    required this.evidenceRefsJson,
    this.expectedOutcome,
    required this.createdAt,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['name'] = Variable<String>(name);
    map['normalized_name'] = Variable<String>(normalizedName);
    map['name_hash'] = Variable<String>(nameHash);
    map['description'] = Variable<String>(description);
    map['content_md'] = Variable<String>(contentMd);
    map['content_hash'] = Variable<String>(contentHash);
    map['scope_kind'] = Variable<String>(scopeKind);
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    map['ownership'] = Variable<String>(ownership);
    map['status'] = Variable<String>(status);
    map['locked'] = Variable<bool>(locked);
    map['revision'] = Variable<int>(revision);
    if (!nullToAbsent || previousVersionJson != null) {
      map['previous_version_json'] = Variable<String>(previousVersionJson);
    }
    if (!nullToAbsent || pendingSuggestionJson != null) {
      map['pending_suggestion_json'] = Variable<String>(pendingSuggestionJson);
    }
    map['evidence_refs_json'] = Variable<String>(evidenceRefsJson);
    if (!nullToAbsent || expectedOutcome != null) {
      map['expected_outcome'] = Variable<String>(expectedOutcome);
    }
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  AssistantSkillsCompanion toCompanion(bool nullToAbsent) {
    return AssistantSkillsCompanion(
      id: Value(id),
      name: Value(name),
      normalizedName: Value(normalizedName),
      nameHash: Value(nameHash),
      description: Value(description),
      contentMd: Value(contentMd),
      contentHash: Value(contentHash),
      scopeKind: Value(scopeKind),
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      ownership: Value(ownership),
      status: Value(status),
      locked: Value(locked),
      revision: Value(revision),
      previousVersionJson: previousVersionJson == null && nullToAbsent
          ? const Value.absent()
          : Value(previousVersionJson),
      pendingSuggestionJson: pendingSuggestionJson == null && nullToAbsent
          ? const Value.absent()
          : Value(pendingSuggestionJson),
      evidenceRefsJson: Value(evidenceRefsJson),
      expectedOutcome: expectedOutcome == null && nullToAbsent
          ? const Value.absent()
          : Value(expectedOutcome),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
    );
  }

  factory AssistantSkillRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AssistantSkillRow(
      id: serializer.fromJson<String>(json['id']),
      name: serializer.fromJson<String>(json['name']),
      normalizedName: serializer.fromJson<String>(json['normalizedName']),
      nameHash: serializer.fromJson<String>(json['nameHash']),
      description: serializer.fromJson<String>(json['description']),
      contentMd: serializer.fromJson<String>(json['contentMd']),
      contentHash: serializer.fromJson<String>(json['contentHash']),
      scopeKind: serializer.fromJson<String>(json['scopeKind']),
      goalId: serializer.fromJson<String?>(json['goalId']),
      ownership: serializer.fromJson<String>(json['ownership']),
      status: serializer.fromJson<String>(json['status']),
      locked: serializer.fromJson<bool>(json['locked']),
      revision: serializer.fromJson<int>(json['revision']),
      previousVersionJson: serializer.fromJson<String?>(
        json['previousVersionJson'],
      ),
      pendingSuggestionJson: serializer.fromJson<String?>(
        json['pendingSuggestionJson'],
      ),
      evidenceRefsJson: serializer.fromJson<String>(json['evidenceRefsJson']),
      expectedOutcome: serializer.fromJson<String?>(json['expectedOutcome']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'name': serializer.toJson<String>(name),
      'normalizedName': serializer.toJson<String>(normalizedName),
      'nameHash': serializer.toJson<String>(nameHash),
      'description': serializer.toJson<String>(description),
      'contentMd': serializer.toJson<String>(contentMd),
      'contentHash': serializer.toJson<String>(contentHash),
      'scopeKind': serializer.toJson<String>(scopeKind),
      'goalId': serializer.toJson<String?>(goalId),
      'ownership': serializer.toJson<String>(ownership),
      'status': serializer.toJson<String>(status),
      'locked': serializer.toJson<bool>(locked),
      'revision': serializer.toJson<int>(revision),
      'previousVersionJson': serializer.toJson<String?>(previousVersionJson),
      'pendingSuggestionJson': serializer.toJson<String?>(
        pendingSuggestionJson,
      ),
      'evidenceRefsJson': serializer.toJson<String>(evidenceRefsJson),
      'expectedOutcome': serializer.toJson<String?>(expectedOutcome),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  AssistantSkillRow copyWith({
    String? id,
    String? name,
    String? normalizedName,
    String? nameHash,
    String? description,
    String? contentMd,
    String? contentHash,
    String? scopeKind,
    Value<String?> goalId = const Value.absent(),
    String? ownership,
    String? status,
    bool? locked,
    int? revision,
    Value<String?> previousVersionJson = const Value.absent(),
    Value<String?> pendingSuggestionJson = const Value.absent(),
    String? evidenceRefsJson,
    Value<String?> expectedOutcome = const Value.absent(),
    int? createdAt,
    int? updatedAt,
  }) => AssistantSkillRow(
    id: id ?? this.id,
    name: name ?? this.name,
    normalizedName: normalizedName ?? this.normalizedName,
    nameHash: nameHash ?? this.nameHash,
    description: description ?? this.description,
    contentMd: contentMd ?? this.contentMd,
    contentHash: contentHash ?? this.contentHash,
    scopeKind: scopeKind ?? this.scopeKind,
    goalId: goalId.present ? goalId.value : this.goalId,
    ownership: ownership ?? this.ownership,
    status: status ?? this.status,
    locked: locked ?? this.locked,
    revision: revision ?? this.revision,
    previousVersionJson: previousVersionJson.present
        ? previousVersionJson.value
        : this.previousVersionJson,
    pendingSuggestionJson: pendingSuggestionJson.present
        ? pendingSuggestionJson.value
        : this.pendingSuggestionJson,
    evidenceRefsJson: evidenceRefsJson ?? this.evidenceRefsJson,
    expectedOutcome: expectedOutcome.present
        ? expectedOutcome.value
        : this.expectedOutcome,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  AssistantSkillRow copyWithCompanion(AssistantSkillsCompanion data) {
    return AssistantSkillRow(
      id: data.id.present ? data.id.value : this.id,
      name: data.name.present ? data.name.value : this.name,
      normalizedName: data.normalizedName.present
          ? data.normalizedName.value
          : this.normalizedName,
      nameHash: data.nameHash.present ? data.nameHash.value : this.nameHash,
      description: data.description.present
          ? data.description.value
          : this.description,
      contentMd: data.contentMd.present ? data.contentMd.value : this.contentMd,
      contentHash: data.contentHash.present
          ? data.contentHash.value
          : this.contentHash,
      scopeKind: data.scopeKind.present ? data.scopeKind.value : this.scopeKind,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      ownership: data.ownership.present ? data.ownership.value : this.ownership,
      status: data.status.present ? data.status.value : this.status,
      locked: data.locked.present ? data.locked.value : this.locked,
      revision: data.revision.present ? data.revision.value : this.revision,
      previousVersionJson: data.previousVersionJson.present
          ? data.previousVersionJson.value
          : this.previousVersionJson,
      pendingSuggestionJson: data.pendingSuggestionJson.present
          ? data.pendingSuggestionJson.value
          : this.pendingSuggestionJson,
      evidenceRefsJson: data.evidenceRefsJson.present
          ? data.evidenceRefsJson.value
          : this.evidenceRefsJson,
      expectedOutcome: data.expectedOutcome.present
          ? data.expectedOutcome.value
          : this.expectedOutcome,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSkillRow(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('normalizedName: $normalizedName, ')
          ..write('nameHash: $nameHash, ')
          ..write('description: $description, ')
          ..write('contentMd: $contentMd, ')
          ..write('contentHash: $contentHash, ')
          ..write('scopeKind: $scopeKind, ')
          ..write('goalId: $goalId, ')
          ..write('ownership: $ownership, ')
          ..write('status: $status, ')
          ..write('locked: $locked, ')
          ..write('revision: $revision, ')
          ..write('previousVersionJson: $previousVersionJson, ')
          ..write('pendingSuggestionJson: $pendingSuggestionJson, ')
          ..write('evidenceRefsJson: $evidenceRefsJson, ')
          ..write('expectedOutcome: $expectedOutcome, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    normalizedName,
    nameHash,
    description,
    contentMd,
    contentHash,
    scopeKind,
    goalId,
    ownership,
    status,
    locked,
    revision,
    previousVersionJson,
    pendingSuggestionJson,
    evidenceRefsJson,
    expectedOutcome,
    createdAt,
    updatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AssistantSkillRow &&
          other.id == this.id &&
          other.name == this.name &&
          other.normalizedName == this.normalizedName &&
          other.nameHash == this.nameHash &&
          other.description == this.description &&
          other.contentMd == this.contentMd &&
          other.contentHash == this.contentHash &&
          other.scopeKind == this.scopeKind &&
          other.goalId == this.goalId &&
          other.ownership == this.ownership &&
          other.status == this.status &&
          other.locked == this.locked &&
          other.revision == this.revision &&
          other.previousVersionJson == this.previousVersionJson &&
          other.pendingSuggestionJson == this.pendingSuggestionJson &&
          other.evidenceRefsJson == this.evidenceRefsJson &&
          other.expectedOutcome == this.expectedOutcome &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt);
}

class AssistantSkillsCompanion extends UpdateCompanion<AssistantSkillRow> {
  final Value<String> id;
  final Value<String> name;
  final Value<String> normalizedName;
  final Value<String> nameHash;
  final Value<String> description;
  final Value<String> contentMd;
  final Value<String> contentHash;
  final Value<String> scopeKind;
  final Value<String?> goalId;
  final Value<String> ownership;
  final Value<String> status;
  final Value<bool> locked;
  final Value<int> revision;
  final Value<String?> previousVersionJson;
  final Value<String?> pendingSuggestionJson;
  final Value<String> evidenceRefsJson;
  final Value<String?> expectedOutcome;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const AssistantSkillsCompanion({
    this.id = const Value.absent(),
    this.name = const Value.absent(),
    this.normalizedName = const Value.absent(),
    this.nameHash = const Value.absent(),
    this.description = const Value.absent(),
    this.contentMd = const Value.absent(),
    this.contentHash = const Value.absent(),
    this.scopeKind = const Value.absent(),
    this.goalId = const Value.absent(),
    this.ownership = const Value.absent(),
    this.status = const Value.absent(),
    this.locked = const Value.absent(),
    this.revision = const Value.absent(),
    this.previousVersionJson = const Value.absent(),
    this.pendingSuggestionJson = const Value.absent(),
    this.evidenceRefsJson = const Value.absent(),
    this.expectedOutcome = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AssistantSkillsCompanion.insert({
    required String id,
    required String name,
    required String normalizedName,
    required String nameHash,
    required String description,
    required String contentMd,
    required String contentHash,
    required String scopeKind,
    this.goalId = const Value.absent(),
    required String ownership,
    required String status,
    this.locked = const Value.absent(),
    this.revision = const Value.absent(),
    this.previousVersionJson = const Value.absent(),
    this.pendingSuggestionJson = const Value.absent(),
    this.evidenceRefsJson = const Value.absent(),
    this.expectedOutcome = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       name = Value(name),
       normalizedName = Value(normalizedName),
       nameHash = Value(nameHash),
       description = Value(description),
       contentMd = Value(contentMd),
       contentHash = Value(contentHash),
       scopeKind = Value(scopeKind),
       ownership = Value(ownership),
       status = Value(status),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<AssistantSkillRow> custom({
    Expression<String>? id,
    Expression<String>? name,
    Expression<String>? normalizedName,
    Expression<String>? nameHash,
    Expression<String>? description,
    Expression<String>? contentMd,
    Expression<String>? contentHash,
    Expression<String>? scopeKind,
    Expression<String>? goalId,
    Expression<String>? ownership,
    Expression<String>? status,
    Expression<bool>? locked,
    Expression<int>? revision,
    Expression<String>? previousVersionJson,
    Expression<String>? pendingSuggestionJson,
    Expression<String>? evidenceRefsJson,
    Expression<String>? expectedOutcome,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (name != null) 'name': name,
      if (normalizedName != null) 'normalized_name': normalizedName,
      if (nameHash != null) 'name_hash': nameHash,
      if (description != null) 'description': description,
      if (contentMd != null) 'content_md': contentMd,
      if (contentHash != null) 'content_hash': contentHash,
      if (scopeKind != null) 'scope_kind': scopeKind,
      if (goalId != null) 'goal_id': goalId,
      if (ownership != null) 'ownership': ownership,
      if (status != null) 'status': status,
      if (locked != null) 'locked': locked,
      if (revision != null) 'revision': revision,
      if (previousVersionJson != null)
        'previous_version_json': previousVersionJson,
      if (pendingSuggestionJson != null)
        'pending_suggestion_json': pendingSuggestionJson,
      if (evidenceRefsJson != null) 'evidence_refs_json': evidenceRefsJson,
      if (expectedOutcome != null) 'expected_outcome': expectedOutcome,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AssistantSkillsCompanion copyWith({
    Value<String>? id,
    Value<String>? name,
    Value<String>? normalizedName,
    Value<String>? nameHash,
    Value<String>? description,
    Value<String>? contentMd,
    Value<String>? contentHash,
    Value<String>? scopeKind,
    Value<String?>? goalId,
    Value<String>? ownership,
    Value<String>? status,
    Value<bool>? locked,
    Value<int>? revision,
    Value<String?>? previousVersionJson,
    Value<String?>? pendingSuggestionJson,
    Value<String>? evidenceRefsJson,
    Value<String?>? expectedOutcome,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return AssistantSkillsCompanion(
      id: id ?? this.id,
      name: name ?? this.name,
      normalizedName: normalizedName ?? this.normalizedName,
      nameHash: nameHash ?? this.nameHash,
      description: description ?? this.description,
      contentMd: contentMd ?? this.contentMd,
      contentHash: contentHash ?? this.contentHash,
      scopeKind: scopeKind ?? this.scopeKind,
      goalId: goalId ?? this.goalId,
      ownership: ownership ?? this.ownership,
      status: status ?? this.status,
      locked: locked ?? this.locked,
      revision: revision ?? this.revision,
      previousVersionJson: previousVersionJson ?? this.previousVersionJson,
      pendingSuggestionJson:
          pendingSuggestionJson ?? this.pendingSuggestionJson,
      evidenceRefsJson: evidenceRefsJson ?? this.evidenceRefsJson,
      expectedOutcome: expectedOutcome ?? this.expectedOutcome,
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
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (normalizedName.present) {
      map['normalized_name'] = Variable<String>(normalizedName.value);
    }
    if (nameHash.present) {
      map['name_hash'] = Variable<String>(nameHash.value);
    }
    if (description.present) {
      map['description'] = Variable<String>(description.value);
    }
    if (contentMd.present) {
      map['content_md'] = Variable<String>(contentMd.value);
    }
    if (contentHash.present) {
      map['content_hash'] = Variable<String>(contentHash.value);
    }
    if (scopeKind.present) {
      map['scope_kind'] = Variable<String>(scopeKind.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (ownership.present) {
      map['ownership'] = Variable<String>(ownership.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (locked.present) {
      map['locked'] = Variable<bool>(locked.value);
    }
    if (revision.present) {
      map['revision'] = Variable<int>(revision.value);
    }
    if (previousVersionJson.present) {
      map['previous_version_json'] = Variable<String>(
        previousVersionJson.value,
      );
    }
    if (pendingSuggestionJson.present) {
      map['pending_suggestion_json'] = Variable<String>(
        pendingSuggestionJson.value,
      );
    }
    if (evidenceRefsJson.present) {
      map['evidence_refs_json'] = Variable<String>(evidenceRefsJson.value);
    }
    if (expectedOutcome.present) {
      map['expected_outcome'] = Variable<String>(expectedOutcome.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSkillsCompanion(')
          ..write('id: $id, ')
          ..write('name: $name, ')
          ..write('normalizedName: $normalizedName, ')
          ..write('nameHash: $nameHash, ')
          ..write('description: $description, ')
          ..write('contentMd: $contentMd, ')
          ..write('contentHash: $contentHash, ')
          ..write('scopeKind: $scopeKind, ')
          ..write('goalId: $goalId, ')
          ..write('ownership: $ownership, ')
          ..write('status: $status, ')
          ..write('locked: $locked, ')
          ..write('revision: $revision, ')
          ..write('previousVersionJson: $previousVersionJson, ')
          ..write('pendingSuggestionJson: $pendingSuggestionJson, ')
          ..write('evidenceRefsJson: $evidenceRefsJson, ')
          ..write('expectedOutcome: $expectedOutcome, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AssistantSkillApplicationsTable extends AssistantSkillApplications
    with
        TableInfo<
          $AssistantSkillApplicationsTable,
          AssistantSkillApplicationRow
        > {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AssistantSkillApplicationsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _skillIdMeta = const VerificationMeta(
    'skillId',
  );
  @override
  late final GeneratedColumn<String> skillId = GeneratedColumn<String>(
    'skill_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES assistant_skills (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _skillRevisionMeta = const VerificationMeta(
    'skillRevision',
  );
  @override
  late final GeneratedColumn<int> skillRevision = GeneratedColumn<int>(
    'skill_revision',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES goals (id)',
    ),
  );
  static const VerificationMeta _expectedOutcomeMeta = const VerificationMeta(
    'expectedOutcome',
  );
  @override
  late final GeneratedColumn<String> expectedOutcome = GeneratedColumn<String>(
    'expected_outcome',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _userAdjustmentsJsonMeta =
      const VerificationMeta('userAdjustmentsJson');
  @override
  late final GeneratedColumn<String> userAdjustmentsJson =
      GeneratedColumn<String>(
        'user_adjustments_json',
        aliasedName,
        true,
        type: DriftSqlType.string,
        requiredDuringInsert: false,
      );
  static const VerificationMeta _appliedAtMeta = const VerificationMeta(
    'appliedAt',
  );
  @override
  late final GeneratedColumn<int> appliedAt = GeneratedColumn<int>(
    'applied_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _evaluationVersionMeta = const VerificationMeta(
    'evaluationVersion',
  );
  @override
  late final GeneratedColumn<int> evaluationVersion = GeneratedColumn<int>(
    'evaluation_version',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _outcomeStatusMeta = const VerificationMeta(
    'outcomeStatus',
  );
  @override
  late final GeneratedColumn<String> outcomeStatus = GeneratedColumn<String>(
    'outcome_status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    $customConstraints:
        'NOT NULL DEFAULT \'pending\' CHECK (outcome_status IN (\'pending\', \'effective\', \'ineffective\', \'inconclusive\', \'invalidated\'))',
    defaultValue: const CustomExpression('\'pending\''),
  );
  static const VerificationMeta _outcomeNoteMeta = const VerificationMeta(
    'outcomeNote',
  );
  @override
  late final GeneratedColumn<String> outcomeNote = GeneratedColumn<String>(
    'outcome_note',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _evaluatedAtMeta = const VerificationMeta(
    'evaluatedAt',
  );
  @override
  late final GeneratedColumn<int> evaluatedAt = GeneratedColumn<int>(
    'evaluated_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    skillId,
    skillRevision,
    missionId,
    goalId,
    expectedOutcome,
    userAdjustmentsJson,
    appliedAt,
    evaluationVersion,
    outcomeStatus,
    outcomeNote,
    evaluatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'assistant_skill_applications';
  @override
  VerificationContext validateIntegrity(
    Insertable<AssistantSkillApplicationRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('skill_id')) {
      context.handle(
        _skillIdMeta,
        skillId.isAcceptableOrUnknown(data['skill_id']!, _skillIdMeta),
      );
    } else if (isInserting) {
      context.missing(_skillIdMeta);
    }
    if (data.containsKey('skill_revision')) {
      context.handle(
        _skillRevisionMeta,
        skillRevision.isAcceptableOrUnknown(
          data['skill_revision']!,
          _skillRevisionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_skillRevisionMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('expected_outcome')) {
      context.handle(
        _expectedOutcomeMeta,
        expectedOutcome.isAcceptableOrUnknown(
          data['expected_outcome']!,
          _expectedOutcomeMeta,
        ),
      );
    }
    if (data.containsKey('user_adjustments_json')) {
      context.handle(
        _userAdjustmentsJsonMeta,
        userAdjustmentsJson.isAcceptableOrUnknown(
          data['user_adjustments_json']!,
          _userAdjustmentsJsonMeta,
        ),
      );
    }
    if (data.containsKey('applied_at')) {
      context.handle(
        _appliedAtMeta,
        appliedAt.isAcceptableOrUnknown(data['applied_at']!, _appliedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_appliedAtMeta);
    }
    if (data.containsKey('evaluation_version')) {
      context.handle(
        _evaluationVersionMeta,
        evaluationVersion.isAcceptableOrUnknown(
          data['evaluation_version']!,
          _evaluationVersionMeta,
        ),
      );
    }
    if (data.containsKey('outcome_status')) {
      context.handle(
        _outcomeStatusMeta,
        outcomeStatus.isAcceptableOrUnknown(
          data['outcome_status']!,
          _outcomeStatusMeta,
        ),
      );
    }
    if (data.containsKey('outcome_note')) {
      context.handle(
        _outcomeNoteMeta,
        outcomeNote.isAcceptableOrUnknown(
          data['outcome_note']!,
          _outcomeNoteMeta,
        ),
      );
    }
    if (data.containsKey('evaluated_at')) {
      context.handle(
        _evaluatedAtMeta,
        evaluatedAt.isAcceptableOrUnknown(
          data['evaluated_at']!,
          _evaluatedAtMeta,
        ),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  AssistantSkillApplicationRow map(
    Map<String, dynamic> data, {
    String? tablePrefix,
  }) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AssistantSkillApplicationRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      skillId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}skill_id'],
      )!,
      skillRevision: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}skill_revision'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      ),
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      expectedOutcome: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}expected_outcome'],
      ),
      userAdjustmentsJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}user_adjustments_json'],
      ),
      appliedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}applied_at'],
      )!,
      evaluationVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}evaluation_version'],
      ),
      outcomeStatus: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}outcome_status'],
      )!,
      outcomeNote: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}outcome_note'],
      ),
      evaluatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}evaluated_at'],
      ),
    );
  }

  @override
  $AssistantSkillApplicationsTable createAlias(String alias) {
    return $AssistantSkillApplicationsTable(attachedDatabase, alias);
  }
}

class AssistantSkillApplicationRow extends DataClass
    implements Insertable<AssistantSkillApplicationRow> {
  final String id;
  final String skillId;
  final int skillRevision;
  final String? missionId;
  final String? goalId;
  final String? expectedOutcome;
  final String? userAdjustmentsJson;
  final int appliedAt;
  final int? evaluationVersion;
  final String outcomeStatus;
  final String? outcomeNote;
  final int? evaluatedAt;
  const AssistantSkillApplicationRow({
    required this.id,
    required this.skillId,
    required this.skillRevision,
    this.missionId,
    this.goalId,
    this.expectedOutcome,
    this.userAdjustmentsJson,
    required this.appliedAt,
    this.evaluationVersion,
    required this.outcomeStatus,
    this.outcomeNote,
    this.evaluatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['skill_id'] = Variable<String>(skillId);
    map['skill_revision'] = Variable<int>(skillRevision);
    if (!nullToAbsent || missionId != null) {
      map['mission_id'] = Variable<String>(missionId);
    }
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    if (!nullToAbsent || expectedOutcome != null) {
      map['expected_outcome'] = Variable<String>(expectedOutcome);
    }
    if (!nullToAbsent || userAdjustmentsJson != null) {
      map['user_adjustments_json'] = Variable<String>(userAdjustmentsJson);
    }
    map['applied_at'] = Variable<int>(appliedAt);
    if (!nullToAbsent || evaluationVersion != null) {
      map['evaluation_version'] = Variable<int>(evaluationVersion);
    }
    map['outcome_status'] = Variable<String>(outcomeStatus);
    if (!nullToAbsent || outcomeNote != null) {
      map['outcome_note'] = Variable<String>(outcomeNote);
    }
    if (!nullToAbsent || evaluatedAt != null) {
      map['evaluated_at'] = Variable<int>(evaluatedAt);
    }
    return map;
  }

  AssistantSkillApplicationsCompanion toCompanion(bool nullToAbsent) {
    return AssistantSkillApplicationsCompanion(
      id: Value(id),
      skillId: Value(skillId),
      skillRevision: Value(skillRevision),
      missionId: missionId == null && nullToAbsent
          ? const Value.absent()
          : Value(missionId),
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      expectedOutcome: expectedOutcome == null && nullToAbsent
          ? const Value.absent()
          : Value(expectedOutcome),
      userAdjustmentsJson: userAdjustmentsJson == null && nullToAbsent
          ? const Value.absent()
          : Value(userAdjustmentsJson),
      appliedAt: Value(appliedAt),
      evaluationVersion: evaluationVersion == null && nullToAbsent
          ? const Value.absent()
          : Value(evaluationVersion),
      outcomeStatus: Value(outcomeStatus),
      outcomeNote: outcomeNote == null && nullToAbsent
          ? const Value.absent()
          : Value(outcomeNote),
      evaluatedAt: evaluatedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(evaluatedAt),
    );
  }

  factory AssistantSkillApplicationRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AssistantSkillApplicationRow(
      id: serializer.fromJson<String>(json['id']),
      skillId: serializer.fromJson<String>(json['skillId']),
      skillRevision: serializer.fromJson<int>(json['skillRevision']),
      missionId: serializer.fromJson<String?>(json['missionId']),
      goalId: serializer.fromJson<String?>(json['goalId']),
      expectedOutcome: serializer.fromJson<String?>(json['expectedOutcome']),
      userAdjustmentsJson: serializer.fromJson<String?>(
        json['userAdjustmentsJson'],
      ),
      appliedAt: serializer.fromJson<int>(json['appliedAt']),
      evaluationVersion: serializer.fromJson<int?>(json['evaluationVersion']),
      outcomeStatus: serializer.fromJson<String>(json['outcomeStatus']),
      outcomeNote: serializer.fromJson<String?>(json['outcomeNote']),
      evaluatedAt: serializer.fromJson<int?>(json['evaluatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'skillId': serializer.toJson<String>(skillId),
      'skillRevision': serializer.toJson<int>(skillRevision),
      'missionId': serializer.toJson<String?>(missionId),
      'goalId': serializer.toJson<String?>(goalId),
      'expectedOutcome': serializer.toJson<String?>(expectedOutcome),
      'userAdjustmentsJson': serializer.toJson<String?>(userAdjustmentsJson),
      'appliedAt': serializer.toJson<int>(appliedAt),
      'evaluationVersion': serializer.toJson<int?>(evaluationVersion),
      'outcomeStatus': serializer.toJson<String>(outcomeStatus),
      'outcomeNote': serializer.toJson<String?>(outcomeNote),
      'evaluatedAt': serializer.toJson<int?>(evaluatedAt),
    };
  }

  AssistantSkillApplicationRow copyWith({
    String? id,
    String? skillId,
    int? skillRevision,
    Value<String?> missionId = const Value.absent(),
    Value<String?> goalId = const Value.absent(),
    Value<String?> expectedOutcome = const Value.absent(),
    Value<String?> userAdjustmentsJson = const Value.absent(),
    int? appliedAt,
    Value<int?> evaluationVersion = const Value.absent(),
    String? outcomeStatus,
    Value<String?> outcomeNote = const Value.absent(),
    Value<int?> evaluatedAt = const Value.absent(),
  }) => AssistantSkillApplicationRow(
    id: id ?? this.id,
    skillId: skillId ?? this.skillId,
    skillRevision: skillRevision ?? this.skillRevision,
    missionId: missionId.present ? missionId.value : this.missionId,
    goalId: goalId.present ? goalId.value : this.goalId,
    expectedOutcome: expectedOutcome.present
        ? expectedOutcome.value
        : this.expectedOutcome,
    userAdjustmentsJson: userAdjustmentsJson.present
        ? userAdjustmentsJson.value
        : this.userAdjustmentsJson,
    appliedAt: appliedAt ?? this.appliedAt,
    evaluationVersion: evaluationVersion.present
        ? evaluationVersion.value
        : this.evaluationVersion,
    outcomeStatus: outcomeStatus ?? this.outcomeStatus,
    outcomeNote: outcomeNote.present ? outcomeNote.value : this.outcomeNote,
    evaluatedAt: evaluatedAt.present ? evaluatedAt.value : this.evaluatedAt,
  );
  AssistantSkillApplicationRow copyWithCompanion(
    AssistantSkillApplicationsCompanion data,
  ) {
    return AssistantSkillApplicationRow(
      id: data.id.present ? data.id.value : this.id,
      skillId: data.skillId.present ? data.skillId.value : this.skillId,
      skillRevision: data.skillRevision.present
          ? data.skillRevision.value
          : this.skillRevision,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      expectedOutcome: data.expectedOutcome.present
          ? data.expectedOutcome.value
          : this.expectedOutcome,
      userAdjustmentsJson: data.userAdjustmentsJson.present
          ? data.userAdjustmentsJson.value
          : this.userAdjustmentsJson,
      appliedAt: data.appliedAt.present ? data.appliedAt.value : this.appliedAt,
      evaluationVersion: data.evaluationVersion.present
          ? data.evaluationVersion.value
          : this.evaluationVersion,
      outcomeStatus: data.outcomeStatus.present
          ? data.outcomeStatus.value
          : this.outcomeStatus,
      outcomeNote: data.outcomeNote.present
          ? data.outcomeNote.value
          : this.outcomeNote,
      evaluatedAt: data.evaluatedAt.present
          ? data.evaluatedAt.value
          : this.evaluatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSkillApplicationRow(')
          ..write('id: $id, ')
          ..write('skillId: $skillId, ')
          ..write('skillRevision: $skillRevision, ')
          ..write('missionId: $missionId, ')
          ..write('goalId: $goalId, ')
          ..write('expectedOutcome: $expectedOutcome, ')
          ..write('userAdjustmentsJson: $userAdjustmentsJson, ')
          ..write('appliedAt: $appliedAt, ')
          ..write('evaluationVersion: $evaluationVersion, ')
          ..write('outcomeStatus: $outcomeStatus, ')
          ..write('outcomeNote: $outcomeNote, ')
          ..write('evaluatedAt: $evaluatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    skillId,
    skillRevision,
    missionId,
    goalId,
    expectedOutcome,
    userAdjustmentsJson,
    appliedAt,
    evaluationVersion,
    outcomeStatus,
    outcomeNote,
    evaluatedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AssistantSkillApplicationRow &&
          other.id == this.id &&
          other.skillId == this.skillId &&
          other.skillRevision == this.skillRevision &&
          other.missionId == this.missionId &&
          other.goalId == this.goalId &&
          other.expectedOutcome == this.expectedOutcome &&
          other.userAdjustmentsJson == this.userAdjustmentsJson &&
          other.appliedAt == this.appliedAt &&
          other.evaluationVersion == this.evaluationVersion &&
          other.outcomeStatus == this.outcomeStatus &&
          other.outcomeNote == this.outcomeNote &&
          other.evaluatedAt == this.evaluatedAt);
}

class AssistantSkillApplicationsCompanion
    extends UpdateCompanion<AssistantSkillApplicationRow> {
  final Value<String> id;
  final Value<String> skillId;
  final Value<int> skillRevision;
  final Value<String?> missionId;
  final Value<String?> goalId;
  final Value<String?> expectedOutcome;
  final Value<String?> userAdjustmentsJson;
  final Value<int> appliedAt;
  final Value<int?> evaluationVersion;
  final Value<String> outcomeStatus;
  final Value<String?> outcomeNote;
  final Value<int?> evaluatedAt;
  final Value<int> rowid;
  const AssistantSkillApplicationsCompanion({
    this.id = const Value.absent(),
    this.skillId = const Value.absent(),
    this.skillRevision = const Value.absent(),
    this.missionId = const Value.absent(),
    this.goalId = const Value.absent(),
    this.expectedOutcome = const Value.absent(),
    this.userAdjustmentsJson = const Value.absent(),
    this.appliedAt = const Value.absent(),
    this.evaluationVersion = const Value.absent(),
    this.outcomeStatus = const Value.absent(),
    this.outcomeNote = const Value.absent(),
    this.evaluatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AssistantSkillApplicationsCompanion.insert({
    required String id,
    required String skillId,
    required int skillRevision,
    this.missionId = const Value.absent(),
    this.goalId = const Value.absent(),
    this.expectedOutcome = const Value.absent(),
    this.userAdjustmentsJson = const Value.absent(),
    required int appliedAt,
    this.evaluationVersion = const Value.absent(),
    this.outcomeStatus = const Value.absent(),
    this.outcomeNote = const Value.absent(),
    this.evaluatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       skillId = Value(skillId),
       skillRevision = Value(skillRevision),
       appliedAt = Value(appliedAt);
  static Insertable<AssistantSkillApplicationRow> custom({
    Expression<String>? id,
    Expression<String>? skillId,
    Expression<int>? skillRevision,
    Expression<String>? missionId,
    Expression<String>? goalId,
    Expression<String>? expectedOutcome,
    Expression<String>? userAdjustmentsJson,
    Expression<int>? appliedAt,
    Expression<int>? evaluationVersion,
    Expression<String>? outcomeStatus,
    Expression<String>? outcomeNote,
    Expression<int>? evaluatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (skillId != null) 'skill_id': skillId,
      if (skillRevision != null) 'skill_revision': skillRevision,
      if (missionId != null) 'mission_id': missionId,
      if (goalId != null) 'goal_id': goalId,
      if (expectedOutcome != null) 'expected_outcome': expectedOutcome,
      if (userAdjustmentsJson != null)
        'user_adjustments_json': userAdjustmentsJson,
      if (appliedAt != null) 'applied_at': appliedAt,
      if (evaluationVersion != null) 'evaluation_version': evaluationVersion,
      if (outcomeStatus != null) 'outcome_status': outcomeStatus,
      if (outcomeNote != null) 'outcome_note': outcomeNote,
      if (evaluatedAt != null) 'evaluated_at': evaluatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AssistantSkillApplicationsCompanion copyWith({
    Value<String>? id,
    Value<String>? skillId,
    Value<int>? skillRevision,
    Value<String?>? missionId,
    Value<String?>? goalId,
    Value<String?>? expectedOutcome,
    Value<String?>? userAdjustmentsJson,
    Value<int>? appliedAt,
    Value<int?>? evaluationVersion,
    Value<String>? outcomeStatus,
    Value<String?>? outcomeNote,
    Value<int?>? evaluatedAt,
    Value<int>? rowid,
  }) {
    return AssistantSkillApplicationsCompanion(
      id: id ?? this.id,
      skillId: skillId ?? this.skillId,
      skillRevision: skillRevision ?? this.skillRevision,
      missionId: missionId ?? this.missionId,
      goalId: goalId ?? this.goalId,
      expectedOutcome: expectedOutcome ?? this.expectedOutcome,
      userAdjustmentsJson: userAdjustmentsJson ?? this.userAdjustmentsJson,
      appliedAt: appliedAt ?? this.appliedAt,
      evaluationVersion: evaluationVersion ?? this.evaluationVersion,
      outcomeStatus: outcomeStatus ?? this.outcomeStatus,
      outcomeNote: outcomeNote ?? this.outcomeNote,
      evaluatedAt: evaluatedAt ?? this.evaluatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (skillId.present) {
      map['skill_id'] = Variable<String>(skillId.value);
    }
    if (skillRevision.present) {
      map['skill_revision'] = Variable<int>(skillRevision.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (expectedOutcome.present) {
      map['expected_outcome'] = Variable<String>(expectedOutcome.value);
    }
    if (userAdjustmentsJson.present) {
      map['user_adjustments_json'] = Variable<String>(
        userAdjustmentsJson.value,
      );
    }
    if (appliedAt.present) {
      map['applied_at'] = Variable<int>(appliedAt.value);
    }
    if (evaluationVersion.present) {
      map['evaluation_version'] = Variable<int>(evaluationVersion.value);
    }
    if (outcomeStatus.present) {
      map['outcome_status'] = Variable<String>(outcomeStatus.value);
    }
    if (outcomeNote.present) {
      map['outcome_note'] = Variable<String>(outcomeNote.value);
    }
    if (evaluatedAt.present) {
      map['evaluated_at'] = Variable<int>(evaluatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AssistantSkillApplicationsCompanion(')
          ..write('id: $id, ')
          ..write('skillId: $skillId, ')
          ..write('skillRevision: $skillRevision, ')
          ..write('missionId: $missionId, ')
          ..write('goalId: $goalId, ')
          ..write('expectedOutcome: $expectedOutcome, ')
          ..write('userAdjustmentsJson: $userAdjustmentsJson, ')
          ..write('appliedAt: $appliedAt, ')
          ..write('evaluationVersion: $evaluationVersion, ')
          ..write('outcomeStatus: $outcomeStatus, ')
          ..write('outcomeNote: $outcomeNote, ')
          ..write('evaluatedAt: $evaluatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $AppSettingsTable extends AppSettings
    with TableInfo<$AppSettingsTable, AppSettingRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $AppSettingsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'app_settings';
  @override
  VerificationContext validateIntegrity(
    Insertable<AppSettingRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  AppSettingRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return AppSettingRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $AppSettingsTable createAlias(String alias) {
    return $AppSettingsTable(attachedDatabase, alias);
  }
}

class AppSettingRow extends DataClass implements Insertable<AppSettingRow> {
  final String key;
  final String value;
  final int updatedAt;
  const AppSettingRow({
    required this.key,
    required this.value,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  AppSettingsCompanion toCompanion(bool nullToAbsent) {
    return AppSettingsCompanion(
      key: Value(key),
      value: Value(value),
      updatedAt: Value(updatedAt),
    );
  }

  factory AppSettingRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return AppSettingRow(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  AppSettingRow copyWith({String? key, String? value, int? updatedAt}) =>
      AppSettingRow(
        key: key ?? this.key,
        value: value ?? this.value,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  AppSettingRow copyWithCompanion(AppSettingsCompanion data) {
    return AppSettingRow(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('AppSettingRow(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is AppSettingRow &&
          other.key == this.key &&
          other.value == this.value &&
          other.updatedAt == this.updatedAt);
}

class AppSettingsCompanion extends UpdateCompanion<AppSettingRow> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const AppSettingsCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  AppSettingsCompanion.insert({
    required String key,
    required String value,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value),
       updatedAt = Value(updatedAt);
  static Insertable<AppSettingRow> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  AppSettingsCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return AppSettingsCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('AppSettingsCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $SearchUsageTable extends SearchUsage
    with TableInfo<$SearchUsageTable, SearchUsageData> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $SearchUsageTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _monthMeta = const VerificationMeta('month');
  @override
  late final GeneratedColumn<String> month = GeneratedColumn<String>(
    'month',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _creditsMeta = const VerificationMeta(
    'credits',
  );
  @override
  late final GeneratedColumn<int> credits = GeneratedColumn<int>(
    'credits',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [month, credits];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'search_usage';
  @override
  VerificationContext validateIntegrity(
    Insertable<SearchUsageData> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('month')) {
      context.handle(
        _monthMeta,
        month.isAcceptableOrUnknown(data['month']!, _monthMeta),
      );
    } else if (isInserting) {
      context.missing(_monthMeta);
    }
    if (data.containsKey('credits')) {
      context.handle(
        _creditsMeta,
        credits.isAcceptableOrUnknown(data['credits']!, _creditsMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {month};
  @override
  SearchUsageData map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return SearchUsageData(
      month: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}month'],
      )!,
      credits: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}credits'],
      )!,
    );
  }

  @override
  $SearchUsageTable createAlias(String alias) {
    return $SearchUsageTable(attachedDatabase, alias);
  }
}

class SearchUsageData extends DataClass implements Insertable<SearchUsageData> {
  final String month;
  final int credits;
  const SearchUsageData({required this.month, required this.credits});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['month'] = Variable<String>(month);
    map['credits'] = Variable<int>(credits);
    return map;
  }

  SearchUsageCompanion toCompanion(bool nullToAbsent) {
    return SearchUsageCompanion(month: Value(month), credits: Value(credits));
  }

  factory SearchUsageData.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return SearchUsageData(
      month: serializer.fromJson<String>(json['month']),
      credits: serializer.fromJson<int>(json['credits']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'month': serializer.toJson<String>(month),
      'credits': serializer.toJson<int>(credits),
    };
  }

  SearchUsageData copyWith({String? month, int? credits}) => SearchUsageData(
    month: month ?? this.month,
    credits: credits ?? this.credits,
  );
  SearchUsageData copyWithCompanion(SearchUsageCompanion data) {
    return SearchUsageData(
      month: data.month.present ? data.month.value : this.month,
      credits: data.credits.present ? data.credits.value : this.credits,
    );
  }

  @override
  String toString() {
    return (StringBuffer('SearchUsageData(')
          ..write('month: $month, ')
          ..write('credits: $credits')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(month, credits);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SearchUsageData &&
          other.month == this.month &&
          other.credits == this.credits);
}

class SearchUsageCompanion extends UpdateCompanion<SearchUsageData> {
  final Value<String> month;
  final Value<int> credits;
  final Value<int> rowid;
  const SearchUsageCompanion({
    this.month = const Value.absent(),
    this.credits = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  SearchUsageCompanion.insert({
    required String month,
    this.credits = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : month = Value(month);
  static Insertable<SearchUsageData> custom({
    Expression<String>? month,
    Expression<int>? credits,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (month != null) 'month': month,
      if (credits != null) 'credits': credits,
      if (rowid != null) 'rowid': rowid,
    });
  }

  SearchUsageCompanion copyWith({
    Value<String>? month,
    Value<int>? credits,
    Value<int>? rowid,
  }) {
    return SearchUsageCompanion(
      month: month ?? this.month,
      credits: credits ?? this.credits,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (month.present) {
      map['month'] = Variable<String>(month.value);
    }
    if (credits.present) {
      map['credits'] = Variable<int>(credits.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('SearchUsageCompanion(')
          ..write('month: $month, ')
          ..write('credits: $credits, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ProactiveInboxTable extends ProactiveInbox
    with TableInfo<$ProactiveInboxTable, ProactiveInboxRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ProactiveInboxTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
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
  static const VerificationMeta _missionIdMeta = const VerificationMeta(
    'missionId',
  );
  @override
  late final GeneratedColumn<String> missionId = GeneratedColumn<String>(
    'mission_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _goalIdMeta = const VerificationMeta('goalId');
  @override
  late final GeneratedColumn<String> goalId = GeneratedColumn<String>(
    'goal_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _analysisVersionMeta = const VerificationMeta(
    'analysisVersion',
  );
  @override
  late final GeneratedColumn<int> analysisVersion = GeneratedColumn<int>(
    'analysis_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _dedupeKeyMeta = const VerificationMeta(
    'dedupeKey',
  );
  @override
  late final GeneratedColumn<String> dedupeKey = GeneratedColumn<String>(
    'dedupe_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _statusMeta = const VerificationMeta('status');
  @override
  late final GeneratedColumn<String> status = GeneratedColumn<String>(
    'status',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _questionMeta = const VerificationMeta(
    'question',
  );
  @override
  late final GeneratedColumn<String> question = GeneratedColumn<String>(
    'question',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _quickRepliesJsonMeta = const VerificationMeta(
    'quickRepliesJson',
  );
  @override
  late final GeneratedColumn<String> quickRepliesJson = GeneratedColumn<String>(
    'quick_replies_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _draftPlanJsonMeta = const VerificationMeta(
    'draftPlanJson',
  );
  @override
  late final GeneratedColumn<String> draftPlanJson = GeneratedColumn<String>(
    'draft_plan_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _contextJsonMeta = const VerificationMeta(
    'contextJson',
  );
  @override
  late final GeneratedColumn<String> contextJson = GeneratedColumn<String>(
    'context_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _errorMeta = const VerificationMeta('error');
  @override
  late final GeneratedColumn<String> error = GeneratedColumn<String>(
    'error',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _attemptsMeta = const VerificationMeta(
    'attempts',
  );
  @override
  late final GeneratedColumn<int> attempts = GeneratedColumn<int>(
    'attempts',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _availableAtMeta = const VerificationMeta(
    'availableAt',
  );
  @override
  late final GeneratedColumn<int> availableAt = GeneratedColumn<int>(
    'available_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _expiresAtMeta = const VerificationMeta(
    'expiresAt',
  );
  @override
  late final GeneratedColumn<int> expiresAt = GeneratedColumn<int>(
    'expires_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _consumedAtMeta = const VerificationMeta(
    'consumedAt',
  );
  @override
  late final GeneratedColumn<int> consumedAt = GeneratedColumn<int>(
    'consumed_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    kind,
    missionId,
    goalId,
    analysisVersion,
    dedupeKey,
    status,
    question,
    quickRepliesJson,
    draftPlanJson,
    contextJson,
    error,
    attempts,
    availableAt,
    createdAt,
    updatedAt,
    expiresAt,
    consumedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'proactive_inbox';
  @override
  VerificationContext validateIntegrity(
    Insertable<ProactiveInboxRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('mission_id')) {
      context.handle(
        _missionIdMeta,
        missionId.isAcceptableOrUnknown(data['mission_id']!, _missionIdMeta),
      );
    }
    if (data.containsKey('goal_id')) {
      context.handle(
        _goalIdMeta,
        goalId.isAcceptableOrUnknown(data['goal_id']!, _goalIdMeta),
      );
    }
    if (data.containsKey('analysis_version')) {
      context.handle(
        _analysisVersionMeta,
        analysisVersion.isAcceptableOrUnknown(
          data['analysis_version']!,
          _analysisVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_analysisVersionMeta);
    }
    if (data.containsKey('dedupe_key')) {
      context.handle(
        _dedupeKeyMeta,
        dedupeKey.isAcceptableOrUnknown(data['dedupe_key']!, _dedupeKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_dedupeKeyMeta);
    }
    if (data.containsKey('status')) {
      context.handle(
        _statusMeta,
        status.isAcceptableOrUnknown(data['status']!, _statusMeta),
      );
    } else if (isInserting) {
      context.missing(_statusMeta);
    }
    if (data.containsKey('question')) {
      context.handle(
        _questionMeta,
        question.isAcceptableOrUnknown(data['question']!, _questionMeta),
      );
    }
    if (data.containsKey('quick_replies_json')) {
      context.handle(
        _quickRepliesJsonMeta,
        quickRepliesJson.isAcceptableOrUnknown(
          data['quick_replies_json']!,
          _quickRepliesJsonMeta,
        ),
      );
    }
    if (data.containsKey('draft_plan_json')) {
      context.handle(
        _draftPlanJsonMeta,
        draftPlanJson.isAcceptableOrUnknown(
          data['draft_plan_json']!,
          _draftPlanJsonMeta,
        ),
      );
    }
    if (data.containsKey('context_json')) {
      context.handle(
        _contextJsonMeta,
        contextJson.isAcceptableOrUnknown(
          data['context_json']!,
          _contextJsonMeta,
        ),
      );
    }
    if (data.containsKey('error')) {
      context.handle(
        _errorMeta,
        error.isAcceptableOrUnknown(data['error']!, _errorMeta),
      );
    }
    if (data.containsKey('attempts')) {
      context.handle(
        _attemptsMeta,
        attempts.isAcceptableOrUnknown(data['attempts']!, _attemptsMeta),
      );
    }
    if (data.containsKey('available_at')) {
      context.handle(
        _availableAtMeta,
        availableAt.isAcceptableOrUnknown(
          data['available_at']!,
          _availableAtMeta,
        ),
      );
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    if (data.containsKey('expires_at')) {
      context.handle(
        _expiresAtMeta,
        expiresAt.isAcceptableOrUnknown(data['expires_at']!, _expiresAtMeta),
      );
    }
    if (data.containsKey('consumed_at')) {
      context.handle(
        _consumedAtMeta,
        consumedAt.isAcceptableOrUnknown(data['consumed_at']!, _consumedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ProactiveInboxRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ProactiveInboxRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      missionId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mission_id'],
      ),
      goalId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}goal_id'],
      ),
      analysisVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}analysis_version'],
      )!,
      dedupeKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}dedupe_key'],
      )!,
      status: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}status'],
      )!,
      question: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}question'],
      ),
      quickRepliesJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}quick_replies_json'],
      ),
      draftPlanJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}draft_plan_json'],
      ),
      contextJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}context_json'],
      ),
      error: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}error'],
      ),
      attempts: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}attempts'],
      )!,
      availableAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}available_at'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
      expiresAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}expires_at'],
      ),
      consumedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}consumed_at'],
      ),
    );
  }

  @override
  $ProactiveInboxTable createAlias(String alias) {
    return $ProactiveInboxTable(attachedDatabase, alias);
  }
}

class ProactiveInboxRow extends DataClass
    implements Insertable<ProactiveInboxRow> {
  final String id;
  final String kind;
  final String? missionId;
  final String? goalId;
  final int analysisVersion;

  /// 同一提示只保留一行；终态记录不会被同键写入复活。
  final String dedupeKey;
  final String status;
  final String? question;
  final String? quickRepliesJson;
  final String? draftPlanJson;
  final String? contextJson;
  final String? error;
  final int attempts;

  /// 下一次可被 claim 的时刻；生成失败时顺延重试。
  final int availableAt;
  final int createdAt;
  final int updatedAt;
  final int? expiresAt;
  final int? consumedAt;
  const ProactiveInboxRow({
    required this.id,
    required this.kind,
    this.missionId,
    this.goalId,
    required this.analysisVersion,
    required this.dedupeKey,
    required this.status,
    this.question,
    this.quickRepliesJson,
    this.draftPlanJson,
    this.contextJson,
    this.error,
    required this.attempts,
    required this.availableAt,
    required this.createdAt,
    required this.updatedAt,
    this.expiresAt,
    this.consumedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['kind'] = Variable<String>(kind);
    if (!nullToAbsent || missionId != null) {
      map['mission_id'] = Variable<String>(missionId);
    }
    if (!nullToAbsent || goalId != null) {
      map['goal_id'] = Variable<String>(goalId);
    }
    map['analysis_version'] = Variable<int>(analysisVersion);
    map['dedupe_key'] = Variable<String>(dedupeKey);
    map['status'] = Variable<String>(status);
    if (!nullToAbsent || question != null) {
      map['question'] = Variable<String>(question);
    }
    if (!nullToAbsent || quickRepliesJson != null) {
      map['quick_replies_json'] = Variable<String>(quickRepliesJson);
    }
    if (!nullToAbsent || draftPlanJson != null) {
      map['draft_plan_json'] = Variable<String>(draftPlanJson);
    }
    if (!nullToAbsent || contextJson != null) {
      map['context_json'] = Variable<String>(contextJson);
    }
    if (!nullToAbsent || error != null) {
      map['error'] = Variable<String>(error);
    }
    map['attempts'] = Variable<int>(attempts);
    map['available_at'] = Variable<int>(availableAt);
    map['created_at'] = Variable<int>(createdAt);
    map['updated_at'] = Variable<int>(updatedAt);
    if (!nullToAbsent || expiresAt != null) {
      map['expires_at'] = Variable<int>(expiresAt);
    }
    if (!nullToAbsent || consumedAt != null) {
      map['consumed_at'] = Variable<int>(consumedAt);
    }
    return map;
  }

  ProactiveInboxCompanion toCompanion(bool nullToAbsent) {
    return ProactiveInboxCompanion(
      id: Value(id),
      kind: Value(kind),
      missionId: missionId == null && nullToAbsent
          ? const Value.absent()
          : Value(missionId),
      goalId: goalId == null && nullToAbsent
          ? const Value.absent()
          : Value(goalId),
      analysisVersion: Value(analysisVersion),
      dedupeKey: Value(dedupeKey),
      status: Value(status),
      question: question == null && nullToAbsent
          ? const Value.absent()
          : Value(question),
      quickRepliesJson: quickRepliesJson == null && nullToAbsent
          ? const Value.absent()
          : Value(quickRepliesJson),
      draftPlanJson: draftPlanJson == null && nullToAbsent
          ? const Value.absent()
          : Value(draftPlanJson),
      contextJson: contextJson == null && nullToAbsent
          ? const Value.absent()
          : Value(contextJson),
      error: error == null && nullToAbsent
          ? const Value.absent()
          : Value(error),
      attempts: Value(attempts),
      availableAt: Value(availableAt),
      createdAt: Value(createdAt),
      updatedAt: Value(updatedAt),
      expiresAt: expiresAt == null && nullToAbsent
          ? const Value.absent()
          : Value(expiresAt),
      consumedAt: consumedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(consumedAt),
    );
  }

  factory ProactiveInboxRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ProactiveInboxRow(
      id: serializer.fromJson<String>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      missionId: serializer.fromJson<String?>(json['missionId']),
      goalId: serializer.fromJson<String?>(json['goalId']),
      analysisVersion: serializer.fromJson<int>(json['analysisVersion']),
      dedupeKey: serializer.fromJson<String>(json['dedupeKey']),
      status: serializer.fromJson<String>(json['status']),
      question: serializer.fromJson<String?>(json['question']),
      quickRepliesJson: serializer.fromJson<String?>(json['quickRepliesJson']),
      draftPlanJson: serializer.fromJson<String?>(json['draftPlanJson']),
      contextJson: serializer.fromJson<String?>(json['contextJson']),
      error: serializer.fromJson<String?>(json['error']),
      attempts: serializer.fromJson<int>(json['attempts']),
      availableAt: serializer.fromJson<int>(json['availableAt']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
      expiresAt: serializer.fromJson<int?>(json['expiresAt']),
      consumedAt: serializer.fromJson<int?>(json['consumedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'kind': serializer.toJson<String>(kind),
      'missionId': serializer.toJson<String?>(missionId),
      'goalId': serializer.toJson<String?>(goalId),
      'analysisVersion': serializer.toJson<int>(analysisVersion),
      'dedupeKey': serializer.toJson<String>(dedupeKey),
      'status': serializer.toJson<String>(status),
      'question': serializer.toJson<String?>(question),
      'quickRepliesJson': serializer.toJson<String?>(quickRepliesJson),
      'draftPlanJson': serializer.toJson<String?>(draftPlanJson),
      'contextJson': serializer.toJson<String?>(contextJson),
      'error': serializer.toJson<String?>(error),
      'attempts': serializer.toJson<int>(attempts),
      'availableAt': serializer.toJson<int>(availableAt),
      'createdAt': serializer.toJson<int>(createdAt),
      'updatedAt': serializer.toJson<int>(updatedAt),
      'expiresAt': serializer.toJson<int?>(expiresAt),
      'consumedAt': serializer.toJson<int?>(consumedAt),
    };
  }

  ProactiveInboxRow copyWith({
    String? id,
    String? kind,
    Value<String?> missionId = const Value.absent(),
    Value<String?> goalId = const Value.absent(),
    int? analysisVersion,
    String? dedupeKey,
    String? status,
    Value<String?> question = const Value.absent(),
    Value<String?> quickRepliesJson = const Value.absent(),
    Value<String?> draftPlanJson = const Value.absent(),
    Value<String?> contextJson = const Value.absent(),
    Value<String?> error = const Value.absent(),
    int? attempts,
    int? availableAt,
    int? createdAt,
    int? updatedAt,
    Value<int?> expiresAt = const Value.absent(),
    Value<int?> consumedAt = const Value.absent(),
  }) => ProactiveInboxRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    missionId: missionId.present ? missionId.value : this.missionId,
    goalId: goalId.present ? goalId.value : this.goalId,
    analysisVersion: analysisVersion ?? this.analysisVersion,
    dedupeKey: dedupeKey ?? this.dedupeKey,
    status: status ?? this.status,
    question: question.present ? question.value : this.question,
    quickRepliesJson: quickRepliesJson.present
        ? quickRepliesJson.value
        : this.quickRepliesJson,
    draftPlanJson: draftPlanJson.present
        ? draftPlanJson.value
        : this.draftPlanJson,
    contextJson: contextJson.present ? contextJson.value : this.contextJson,
    error: error.present ? error.value : this.error,
    attempts: attempts ?? this.attempts,
    availableAt: availableAt ?? this.availableAt,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    expiresAt: expiresAt.present ? expiresAt.value : this.expiresAt,
    consumedAt: consumedAt.present ? consumedAt.value : this.consumedAt,
  );
  ProactiveInboxRow copyWithCompanion(ProactiveInboxCompanion data) {
    return ProactiveInboxRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      missionId: data.missionId.present ? data.missionId.value : this.missionId,
      goalId: data.goalId.present ? data.goalId.value : this.goalId,
      analysisVersion: data.analysisVersion.present
          ? data.analysisVersion.value
          : this.analysisVersion,
      dedupeKey: data.dedupeKey.present ? data.dedupeKey.value : this.dedupeKey,
      status: data.status.present ? data.status.value : this.status,
      question: data.question.present ? data.question.value : this.question,
      quickRepliesJson: data.quickRepliesJson.present
          ? data.quickRepliesJson.value
          : this.quickRepliesJson,
      draftPlanJson: data.draftPlanJson.present
          ? data.draftPlanJson.value
          : this.draftPlanJson,
      contextJson: data.contextJson.present
          ? data.contextJson.value
          : this.contextJson,
      error: data.error.present ? data.error.value : this.error,
      attempts: data.attempts.present ? data.attempts.value : this.attempts,
      availableAt: data.availableAt.present
          ? data.availableAt.value
          : this.availableAt,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
      expiresAt: data.expiresAt.present ? data.expiresAt.value : this.expiresAt,
      consumedAt: data.consumedAt.present
          ? data.consumedAt.value
          : this.consumedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ProactiveInboxRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('missionId: $missionId, ')
          ..write('goalId: $goalId, ')
          ..write('analysisVersion: $analysisVersion, ')
          ..write('dedupeKey: $dedupeKey, ')
          ..write('status: $status, ')
          ..write('question: $question, ')
          ..write('quickRepliesJson: $quickRepliesJson, ')
          ..write('draftPlanJson: $draftPlanJson, ')
          ..write('contextJson: $contextJson, ')
          ..write('error: $error, ')
          ..write('attempts: $attempts, ')
          ..write('availableAt: $availableAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('consumedAt: $consumedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    missionId,
    goalId,
    analysisVersion,
    dedupeKey,
    status,
    question,
    quickRepliesJson,
    draftPlanJson,
    contextJson,
    error,
    attempts,
    availableAt,
    createdAt,
    updatedAt,
    expiresAt,
    consumedAt,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProactiveInboxRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.missionId == this.missionId &&
          other.goalId == this.goalId &&
          other.analysisVersion == this.analysisVersion &&
          other.dedupeKey == this.dedupeKey &&
          other.status == this.status &&
          other.question == this.question &&
          other.quickRepliesJson == this.quickRepliesJson &&
          other.draftPlanJson == this.draftPlanJson &&
          other.contextJson == this.contextJson &&
          other.error == this.error &&
          other.attempts == this.attempts &&
          other.availableAt == this.availableAt &&
          other.createdAt == this.createdAt &&
          other.updatedAt == this.updatedAt &&
          other.expiresAt == this.expiresAt &&
          other.consumedAt == this.consumedAt);
}

class ProactiveInboxCompanion extends UpdateCompanion<ProactiveInboxRow> {
  final Value<String> id;
  final Value<String> kind;
  final Value<String?> missionId;
  final Value<String?> goalId;
  final Value<int> analysisVersion;
  final Value<String> dedupeKey;
  final Value<String> status;
  final Value<String?> question;
  final Value<String?> quickRepliesJson;
  final Value<String?> draftPlanJson;
  final Value<String?> contextJson;
  final Value<String?> error;
  final Value<int> attempts;
  final Value<int> availableAt;
  final Value<int> createdAt;
  final Value<int> updatedAt;
  final Value<int?> expiresAt;
  final Value<int?> consumedAt;
  final Value<int> rowid;
  const ProactiveInboxCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.missionId = const Value.absent(),
    this.goalId = const Value.absent(),
    this.analysisVersion = const Value.absent(),
    this.dedupeKey = const Value.absent(),
    this.status = const Value.absent(),
    this.question = const Value.absent(),
    this.quickRepliesJson = const Value.absent(),
    this.draftPlanJson = const Value.absent(),
    this.contextJson = const Value.absent(),
    this.error = const Value.absent(),
    this.attempts = const Value.absent(),
    this.availableAt = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.expiresAt = const Value.absent(),
    this.consumedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ProactiveInboxCompanion.insert({
    required String id,
    required String kind,
    this.missionId = const Value.absent(),
    this.goalId = const Value.absent(),
    required int analysisVersion,
    required String dedupeKey,
    required String status,
    this.question = const Value.absent(),
    this.quickRepliesJson = const Value.absent(),
    this.draftPlanJson = const Value.absent(),
    this.contextJson = const Value.absent(),
    this.error = const Value.absent(),
    this.attempts = const Value.absent(),
    this.availableAt = const Value.absent(),
    required int createdAt,
    required int updatedAt,
    this.expiresAt = const Value.absent(),
    this.consumedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       kind = Value(kind),
       analysisVersion = Value(analysisVersion),
       dedupeKey = Value(dedupeKey),
       status = Value(status),
       createdAt = Value(createdAt),
       updatedAt = Value(updatedAt);
  static Insertable<ProactiveInboxRow> custom({
    Expression<String>? id,
    Expression<String>? kind,
    Expression<String>? missionId,
    Expression<String>? goalId,
    Expression<int>? analysisVersion,
    Expression<String>? dedupeKey,
    Expression<String>? status,
    Expression<String>? question,
    Expression<String>? quickRepliesJson,
    Expression<String>? draftPlanJson,
    Expression<String>? contextJson,
    Expression<String>? error,
    Expression<int>? attempts,
    Expression<int>? availableAt,
    Expression<int>? createdAt,
    Expression<int>? updatedAt,
    Expression<int>? expiresAt,
    Expression<int>? consumedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (missionId != null) 'mission_id': missionId,
      if (goalId != null) 'goal_id': goalId,
      if (analysisVersion != null) 'analysis_version': analysisVersion,
      if (dedupeKey != null) 'dedupe_key': dedupeKey,
      if (status != null) 'status': status,
      if (question != null) 'question': question,
      if (quickRepliesJson != null) 'quick_replies_json': quickRepliesJson,
      if (draftPlanJson != null) 'draft_plan_json': draftPlanJson,
      if (contextJson != null) 'context_json': contextJson,
      if (error != null) 'error': error,
      if (attempts != null) 'attempts': attempts,
      if (availableAt != null) 'available_at': availableAt,
      if (createdAt != null) 'created_at': createdAt,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (expiresAt != null) 'expires_at': expiresAt,
      if (consumedAt != null) 'consumed_at': consumedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ProactiveInboxCompanion copyWith({
    Value<String>? id,
    Value<String>? kind,
    Value<String?>? missionId,
    Value<String?>? goalId,
    Value<int>? analysisVersion,
    Value<String>? dedupeKey,
    Value<String>? status,
    Value<String?>? question,
    Value<String?>? quickRepliesJson,
    Value<String?>? draftPlanJson,
    Value<String?>? contextJson,
    Value<String?>? error,
    Value<int>? attempts,
    Value<int>? availableAt,
    Value<int>? createdAt,
    Value<int>? updatedAt,
    Value<int?>? expiresAt,
    Value<int?>? consumedAt,
    Value<int>? rowid,
  }) {
    return ProactiveInboxCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      missionId: missionId ?? this.missionId,
      goalId: goalId ?? this.goalId,
      analysisVersion: analysisVersion ?? this.analysisVersion,
      dedupeKey: dedupeKey ?? this.dedupeKey,
      status: status ?? this.status,
      question: question ?? this.question,
      quickRepliesJson: quickRepliesJson ?? this.quickRepliesJson,
      draftPlanJson: draftPlanJson ?? this.draftPlanJson,
      contextJson: contextJson ?? this.contextJson,
      error: error ?? this.error,
      attempts: attempts ?? this.attempts,
      availableAt: availableAt ?? this.availableAt,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      expiresAt: expiresAt ?? this.expiresAt,
      consumedAt: consumedAt ?? this.consumedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (missionId.present) {
      map['mission_id'] = Variable<String>(missionId.value);
    }
    if (goalId.present) {
      map['goal_id'] = Variable<String>(goalId.value);
    }
    if (analysisVersion.present) {
      map['analysis_version'] = Variable<int>(analysisVersion.value);
    }
    if (dedupeKey.present) {
      map['dedupe_key'] = Variable<String>(dedupeKey.value);
    }
    if (status.present) {
      map['status'] = Variable<String>(status.value);
    }
    if (question.present) {
      map['question'] = Variable<String>(question.value);
    }
    if (quickRepliesJson.present) {
      map['quick_replies_json'] = Variable<String>(quickRepliesJson.value);
    }
    if (draftPlanJson.present) {
      map['draft_plan_json'] = Variable<String>(draftPlanJson.value);
    }
    if (contextJson.present) {
      map['context_json'] = Variable<String>(contextJson.value);
    }
    if (error.present) {
      map['error'] = Variable<String>(error.value);
    }
    if (attempts.present) {
      map['attempts'] = Variable<int>(attempts.value);
    }
    if (availableAt.present) {
      map['available_at'] = Variable<int>(availableAt.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (expiresAt.present) {
      map['expires_at'] = Variable<int>(expiresAt.value);
    }
    if (consumedAt.present) {
      map['consumed_at'] = Variable<int>(consumedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ProactiveInboxCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('missionId: $missionId, ')
          ..write('goalId: $goalId, ')
          ..write('analysisVersion: $analysisVersion, ')
          ..write('dedupeKey: $dedupeKey, ')
          ..write('status: $status, ')
          ..write('question: $question, ')
          ..write('quickRepliesJson: $quickRepliesJson, ')
          ..write('draftPlanJson: $draftPlanJson, ')
          ..write('contextJson: $contextJson, ')
          ..write('error: $error, ')
          ..write('attempts: $attempts, ')
          ..write('availableAt: $availableAt, ')
          ..write('createdAt: $createdAt, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('expiresAt: $expiresAt, ')
          ..write('consumedAt: $consumedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  late final $GoalsTable goals = $GoalsTable(this);
  late final $GoalNodesTable goalNodes = $GoalNodesTable(this);
  late final $MissionsTable missions = $MissionsTable(this);
  late final Trigger missionsOwnershipInsert = Trigger(
    'CREATE TRIGGER missions_ownership_insert BEFORE INSERT ON missions WHEN NEW.goal_node_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM goal_nodes WHERE id = NEW.goal_node_id AND goal_id = NEW.goal_id) BEGIN SELECT RAISE (ABORT, \'mission node must belong to goal\'); END',
    'missions_ownership_insert',
  );
  late final Trigger missionsOwnershipUpdate = Trigger(
    'CREATE TRIGGER missions_ownership_update BEFORE UPDATE OF goal_id, goal_node_id ON missions WHEN NEW.goal_node_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM goal_nodes WHERE id = NEW.goal_node_id AND goal_id = NEW.goal_id) BEGIN SELECT RAISE (ABORT, \'mission node must belong to goal\'); END',
    'missions_ownership_update',
  );
  late final $ImportReceiptsTable importReceipts = $ImportReceiptsTable(this);
  late final Index goalNodesSiblings = Index(
    'goal_nodes_siblings',
    'CREATE INDEX goal_nodes_siblings ON goal_nodes (goal_id, parent_node_id, order_index)',
  );
  late final Index importReceiptsContent = Index(
    'import_receipts_content',
    'CREATE INDEX import_receipts_content ON import_receipts (schema_name, content_sha256)',
  );
  late final $MissionScheduleRevisionsTable missionScheduleRevisions =
      $MissionScheduleRevisionsTable(this);
  late final $ExecutionPlansTable executionPlans = $ExecutionPlansTable(this);
  late final $ExecutionEventsTable executionEvents = $ExecutionEventsTable(
    this,
  );
  late final $FailureRecordsTable failureRecords = $FailureRecordsTable(this);
  late final $EvidenceRecordsTable evidenceRecords = $EvidenceRecordsTable(
    this,
  );
  late final Index missionsGoalNode = Index(
    'missions_goal_node',
    'CREATE INDEX missions_goal_node ON missions (goal_id, goal_node_id)',
  );
  late final Index executionEventsOneStart = Index(
    'execution_events_one_start',
    'CREATE UNIQUE INDEX execution_events_one_start ON execution_events (mission_id) WHERE type = \'START\'',
  );
  late final Index executionEventsOneEnd = Index(
    'execution_events_one_end',
    'CREATE UNIQUE INDEX execution_events_one_end ON execution_events (mission_id) WHERE type = \'END\'',
  );
  late final Index missionScheduleFixed = Index(
    'mission_schedule_fixed',
    'CREATE INDEX mission_schedule_fixed ON mission_schedule_revisions (time_policy, fixed_start_at, mission_id, revision_number)',
  );
  late final Index evidenceRecordsMission = Index(
    'evidence_records_mission',
    'CREATE INDEX evidence_records_mission ON evidence_records (mission_id, submitted_at, id)',
  );
  late final $AssistantSessionsTable assistantSessions =
      $AssistantSessionsTable(this);
  late final $AssistantSessionRecordsTable assistantSessionRecords =
      $AssistantSessionRecordsTable(this);
  late final $OperationReceiptsTable operationReceipts =
      $OperationReceiptsTable(this);
  late final $RecordsTable records = $RecordsTable(this);
  late final $UserExecutionReportsTable userExecutionReports =
      $UserExecutionReportsTable(this);
  late final $AnalysisJobsTable analysisJobs = $AnalysisJobsTable(this);
  late final $AnalysisVersionsTable analysisVersions = $AnalysisVersionsTable(
    this,
  );
  late final $AssistantNotesTable assistantNotes = $AssistantNotesTable(this);
  late final $AssistantSkillsTable assistantSkills = $AssistantSkillsTable(
    this,
  );
  late final $AssistantSkillApplicationsTable assistantSkillApplications =
      $AssistantSkillApplicationsTable(this);
  late final $AppSettingsTable appSettings = $AppSettingsTable(this);
  late final $SearchUsageTable searchUsage = $SearchUsageTable(this);
  late final $ProactiveInboxTable proactiveInbox = $ProactiveInboxTable(this);
  late final Index assistantSessionsUpdated = Index(
    'assistant_sessions_updated',
    'CREATE INDEX assistant_sessions_updated ON assistant_sessions (updated_at, id)',
  );
  late final Index operationReceiptsEntity = Index(
    'operation_receipts_entity',
    'CREATE INDEX operation_receipts_entity ON operation_receipts (kind, entity_id)',
  );
  late final Index recordsScope = Index(
    'records_scope',
    'CREATE INDEX records_scope ON records (goal_id, goal_node_id, occurred_at)',
  );
  late final Index recordsDay = Index(
    'records_day',
    'CREATE INDEX records_day ON records (occurred_at, id)',
  );
  late final Index userReportsMission = Index(
    'user_reports_mission',
    'CREATE INDEX user_reports_mission ON user_execution_reports (mission_id, reported_at)',
  );
  late final Index analysisJobsDue = Index(
    'analysis_jobs_due',
    'CREATE INDEX analysis_jobs_due ON analysis_jobs (status, available_at, scope)',
  );
  late final Index analysisVersionsTarget = Index(
    'analysis_versions_target',
    'CREATE INDEX analysis_versions_target ON analysis_versions (scope, target_id, created_at DESC)',
  );
  late final Index assistantNotesActiveTitle = Index(
    'assistant_notes_active_title',
    'CREATE UNIQUE INDEX assistant_notes_active_title ON assistant_notes (scope_kind, coalesce(goal_id, \'\'), normalized_title) WHERE forgotten = 0',
  );
  late final Index assistantNotesScope = Index(
    'assistant_notes_scope',
    'CREATE INDEX assistant_notes_scope ON assistant_notes (forgotten, scope_kind, goal_id, updated_at)',
  );
  late final Index assistantNotesTombstone = Index(
    'assistant_notes_tombstone',
    'CREATE INDEX assistant_notes_tombstone ON assistant_notes (forgotten, title_hash)',
  );
  late final Index assistantSkillsActiveName = Index(
    'assistant_skills_active_name',
    'CREATE UNIQUE INDEX assistant_skills_active_name ON assistant_skills (normalized_name) WHERE status != \'deleted\'',
  );
  late final Index assistantSkillsScope = Index(
    'assistant_skills_scope',
    'CREATE INDEX assistant_skills_scope ON assistant_skills (status, scope_kind, goal_id, updated_at)',
  );
  late final Index assistantSkillsContentHash = Index(
    'assistant_skills_content_hash',
    'CREATE INDEX assistant_skills_content_hash ON assistant_skills (status, content_hash)',
  );
  late final Index assistantSkillAppsSkill = Index(
    'assistant_skill_apps_skill',
    'CREATE INDEX assistant_skill_apps_skill ON assistant_skill_applications (skill_id, skill_revision, applied_at)',
  );
  late final Index assistantSkillAppsMission = Index(
    'assistant_skill_apps_mission',
    'CREATE INDEX assistant_skill_apps_mission ON assistant_skill_applications (mission_id)',
  );
  late final Index assistantSkillAppsGoal = Index(
    'assistant_skill_apps_goal',
    'CREATE INDEX assistant_skill_apps_goal ON assistant_skill_applications (goal_id, applied_at)',
  );
  late final Index proactiveInboxDedupe = Index(
    'proactive_inbox_dedupe',
    'CREATE UNIQUE INDEX IF NOT EXISTS proactive_inbox_dedupe ON proactive_inbox (dedupe_key)',
  );
  late final Index proactiveInboxStatusAvailable = Index(
    'proactive_inbox_status_available',
    'CREATE INDEX IF NOT EXISTS proactive_inbox_status_available ON proactive_inbox (status, available_at)',
  );
  late final Index proactiveInboxMissionVersion = Index(
    'proactive_inbox_mission_version',
    'CREATE INDEX IF NOT EXISTS proactive_inbox_mission_version ON proactive_inbox (mission_id, analysis_version)',
  );
  late final Index proactiveInboxGoal = Index(
    'proactive_inbox_goal',
    'CREATE INDEX IF NOT EXISTS proactive_inbox_goal ON proactive_inbox (goal_id)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    goals,
    goalNodes,
    missions,
    missionsOwnershipInsert,
    missionsOwnershipUpdate,
    importReceipts,
    goalNodesSiblings,
    importReceiptsContent,
    missionScheduleRevisions,
    executionPlans,
    executionEvents,
    failureRecords,
    evidenceRecords,
    missionsGoalNode,
    executionEventsOneStart,
    executionEventsOneEnd,
    missionScheduleFixed,
    evidenceRecordsMission,
    assistantSessions,
    assistantSessionRecords,
    operationReceipts,
    records,
    userExecutionReports,
    analysisJobs,
    analysisVersions,
    assistantNotes,
    assistantSkills,
    assistantSkillApplications,
    appSettings,
    searchUsage,
    proactiveInbox,
    assistantSessionsUpdated,
    operationReceiptsEntity,
    recordsScope,
    recordsDay,
    userReportsMission,
    analysisJobsDue,
    analysisVersionsTarget,
    assistantNotesActiveTitle,
    assistantNotesScope,
    assistantNotesTombstone,
    assistantSkillsActiveName,
    assistantSkillsScope,
    assistantSkillsContentHash,
    assistantSkillAppsSkill,
    assistantSkillAppsMission,
    assistantSkillAppsGoal,
    proactiveInboxDedupe,
    proactiveInboxStatusAvailable,
    proactiveInboxMissionVersion,
    proactiveInboxGoal,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'missions',
        limitUpdateKind: UpdateKind.insert,
      ),
      result: [],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'missions',
        limitUpdateKind: UpdateKind.update,
      ),
      result: [],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'assistant_skills',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [
        TableUpdate('assistant_skill_applications', kind: UpdateKind.delete),
      ],
    ),
  ]);
}
