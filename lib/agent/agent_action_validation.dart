import 'agent_action_catalog.dart';
import 'agent_error.dart';

/// Returns the catalog definition for [actionName], or `null` when unknown.
Map<String, dynamic>? findAgentActionDefinition(String actionName) {
  for (final action in agentActionCatalog) {
    if (action['name'] == actionName) return action;
  }
  return null;
}

/// Validates [params] against the JSON Schema advertised for [actionName] in
/// [agentActionCatalog].
///
/// Enforces the catalog contract before dispatch: required properties, value
/// types, enums, bounds, item constraints, and `additionalProperties: false`
/// (including nested objects) so the executor never silently accepts input the
/// published schema rejects. Throws [AgentError] with
/// [AgentErrorCode.invalidParams] on any violation.
void validateAgentActionParams(
  String actionName,
  Map<String, dynamic> params, {
  Map<String, dynamic>? definition,
}) {
  final resolved = definition ?? findAgentActionDefinition(actionName);
  final schema = resolved?['inputSchema'];
  if (schema is! Map) return;
  _validateObject(
    actionName: actionName,
    path: '',
    value: params,
    schema: Map<String, dynamic>.from(schema),
  );
}

void _validateObject({
  required String actionName,
  required String path,
  required Map<String, dynamic> value,
  required Map<String, dynamic> schema,
}) {
  final properties = schema['properties'];
  final propertySchemas = <String, Map<String, dynamic>>{
    if (properties is Map)
      for (final entry in properties.entries)
        if (entry.key is String && entry.value is Map)
          entry.key as String: Map<String, dynamic>.from(entry.value as Map),
  };

  final required = schema['required'];
  if (required is List) {
    final missing = <String>[
      for (final key in required)
        if (key is String && !value.containsKey(key)) key,
    ];
    if (missing.isNotEmpty) {
      throw AgentError.invalidParams(
        'Missing required parameter(s) '
        '${missing.map((key) => '"${_joinPath(path, key)}"').join(', ')} '
        'for action "$actionName".',
        details: {'action': actionName, 'missingProperties': missing},
      );
    }
  }

  final additional = schema['additionalProperties'];
  final unknown = <String>[
    if (additional == false)
      for (final key in value.keys)
        if (!propertySchemas.containsKey(key)) key,
  ];
  if (unknown.isNotEmpty) {
    unknown.sort();
    throw AgentError.invalidParams(
      'Unknown parameter(s) '
      '${unknown.map((key) => '"${_joinPath(path, key)}"').join(', ')} '
      'for action "$actionName".',
      details: {
        'action': actionName,
        'unknownProperties': unknown,
        'allowedProperties': propertySchemas.keys.toList(),
      },
    );
  }

  for (final entry in value.entries) {
    final fullPath = _joinPath(path, entry.key);
    final propertySchema = propertySchemas[entry.key];
    if (propertySchema != null) {
      _validateValue(actionName, fullPath, entry.value, propertySchema);
    } else if (additional is Map) {
      _validateValue(
        actionName,
        fullPath,
        entry.value,
        Map<String, dynamic>.from(additional),
      );
    }
  }
}

void _validateValue(
  String actionName,
  String path,
  Object? value,
  Map<String, dynamic> schema,
) {
  final expectedType = schema['type'];
  switch (expectedType) {
    case 'object':
      if (value is! Map) {
        throw _typeError(actionName, path, 'an object');
      }
      final object = <String, dynamic>{};
      for (final entry in value.entries) {
        if (entry.key is! String) {
          throw _typeError(actionName, path, 'an object with string keys');
        }
        object[entry.key as String] = entry.value;
      }
      _validateObject(
        actionName: actionName,
        path: path,
        value: object,
        schema: schema,
      );
      return;
    case 'array':
      if (value is! List) {
        throw _typeError(actionName, path, 'an array');
      }
      final minItems = schema['minItems'];
      if (minItems is int && value.length < minItems) {
        throw AgentError.invalidParams(
          'Parameter "$path" must contain at least $minItems item(s).',
          details: {
            'action': actionName,
            'parameter': path,
            'minItems': minItems,
          },
        );
      }
      final items = schema['items'];
      if (items is Map) {
        final itemSchema = Map<String, dynamic>.from(items);
        for (var index = 0; index < value.length; index++) {
          _validateValue(actionName, '$path[$index]', value[index], itemSchema);
        }
      }
      return;
    case 'string':
      if (value is! String) {
        throw _typeError(actionName, path, 'a string');
      }
      final minLength = schema['minLength'];
      if (minLength is int && value.length < minLength) {
        throw AgentError.invalidParams(
          'Parameter "$path" must be at least $minLength character(s).',
          details: {
            'action': actionName,
            'parameter': path,
            'minLength': minLength,
          },
        );
      }
      break;
    case 'integer':
      if (value is! int) {
        throw _typeError(actionName, path, 'an integer');
      }
      final minimum = schema['minimum'];
      if (minimum is int && value < minimum) {
        throw AgentError.invalidParams(
          'Parameter "$path" must be >= $minimum.',
          details: {
            'action': actionName,
            'parameter': path,
            'minimum': minimum,
          },
        );
      }
      final maximum = schema['maximum'];
      if (maximum is int && value > maximum) {
        throw AgentError.invalidParams(
          'Parameter "$path" must be <= $maximum.',
          details: {
            'action': actionName,
            'parameter': path,
            'maximum': maximum,
          },
        );
      }
      break;
    case 'boolean':
      if (value is! bool) {
        throw _typeError(actionName, path, 'a boolean');
      }
      break;
  }

  final allowed = schema['enum'];
  if (allowed is List && !allowed.contains(value)) {
    throw AgentError.invalidParams(
      'Invalid value for "$path" in action "$actionName".',
      details: {'action': actionName, 'parameter': path, 'allowed': allowed},
    );
  }
}

AgentError _typeError(String actionName, String path, String expected) {
  return AgentError.invalidParams(
    'Parameter "$path" must be $expected.',
    details: {'action': actionName, 'parameter': path},
  );
}

String _joinPath(String prefix, String key) =>
    prefix.isEmpty ? key : '$prefix.$key';
