import 'agent_constants.dart';

/// Static JSON Schema catalog exposed by `GET /v1/actions`.
///
/// Designed so external scripts and future MCP bridges can generate tool
/// definitions directly from the live catalog.
const List<Map<String, dynamic>> agentActionCatalog = [
  {
    'name': 'navigate.tab',
    'description': 'Switch to one of the five main navigation tabs.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'required': ['tab'],
      'additionalProperties': false,
      'properties': {
        'tab': {
          'type': 'string',
          'enum': ['movies', 'series', 'calendar', 'activity', 'settings'],
        },
        'waitForIdle': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'navigate.back',
    'description': 'Pop the top route when the router stack can go back.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'waitForIdle': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'navigate.route',
    'description':
        'Navigate to a known route without extra payload (excludes /player).',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'required': ['route'],
      'additionalProperties': false,
      'properties': {
        'route': {'type': 'string', 'minLength': 1},
        'push': {'type': 'boolean', 'default': false},
        'waitForIdle': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'activity.subtab',
    'description':
        'Switch the Activity screen to a named subtab (queue, history, torrents, watching).',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'required': ['subtab'],
      'additionalProperties': false,
      'properties': {
        'subtab': {
          'type': 'string',
          'enum': ['queue', 'history', 'torrents', 'watching'],
        },
        'waitForIdle': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'movies.list',
    'description': 'List movies from the active Radarr instance.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'refresh': {'type': 'boolean', 'default': false},
        'search': {'type': 'string'},
      },
    },
  },
  {
    'name': 'series.list',
    'description': 'List series from the active Sonarr instance.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'refresh': {'type': 'boolean', 'default': false},
        'search': {'type': 'string'},
      },
    },
  },
  {
    'name': 'calendar.list',
    'description': 'List upcoming calendar events across Radarr and Sonarr.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'refresh': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'queue.list',
    'description':
        'List current download queue items across Radarr and Sonarr.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'refresh': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'watching.list',
    'description':
        'List Jellyfin Continue Watching and Next Up items matched to the library.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'refresh': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'torrents.list',
    'description':
        'List torrents from the active qBittorrent instance without magnetUri.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'refresh': {'type': 'boolean', 'default': false},
      },
    },
  },
  {
    'name': 'torrents.retryAuth',
    'description':
        'Explicitly clear the agent qBittorrent auth lock (engaged by upstreamUnauthorized with cachedAuthLock=true) and retry loading torrents.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {},
    },
  },
  {
    'name': 'history.list',
    'description':
        'Read Radarr/Sonarr history directly from repositories with isolated filter and per-instance pagination.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'eventType': {
          'type': 'string',
          'enum': [
            'grabbed',
            'imported',
            'failed',
            'deleted',
            'renamed',
            'ignored',
          ],
        },
        'instanceId': {'type': 'string'},
        'page': {'type': 'integer', 'minimum': 1, 'default': 1},
        'pageSize': {
          'type': 'integer',
          'minimum': 1,
          'maximum': 100,
          'default': agentHistoryDefaultPageSize,
        },
        'cursors': {
          'type': 'object',
          'additionalProperties': {'type': 'integer', 'minimum': 1},
        },
      },
    },
  },
  {
    'name': 'instances.add',
    'description':
        'Validate and persist a Radarr, Sonarr, qBittorrent, or Jellyfin instance through validateAndSaveInstance. Secrets are accepted on input only and never returned.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'required': ['type', 'label', 'url'],
      'additionalProperties': false,
      'properties': {
        'type': {
          'type': 'string',
          'enum': ['radarr', 'sonarr', 'qbittorrent', 'jellyfin'],
        },
        'label': {'type': 'string', 'minLength': 1},
        'url': {'type': 'string', 'minLength': 1},
        'alternativeUrl': {'type': 'string'},
        'apiKey': {'type': 'string'},
        'username': {'type': 'string'},
        'password': {'type': 'string'},
        'mode': {
          'type': 'string',
          'enum': ['normal', 'slow'],
          'default': 'normal',
        },
        'headers': {
          'type': 'array',
          'items': {
            'type': 'object',
            'required': ['name', 'value'],
            'properties': {
              'name': {'type': 'string'},
              'value': {'type': 'string'},
            },
          },
        },
      },
    },
  },
  {
    'name': 'torrents.pause',
    'description':
        'Pause one or more torrents and wait up to 5x1s for qBittorrent to settle.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'required': ['hashes'],
      'additionalProperties': false,
      'properties': {
        'hashes': {
          'type': 'array',
          'minItems': 1,
          'items': {'type': 'string', 'minLength': 1},
        },
      },
    },
  },
  {
    'name': 'torrents.resume',
    'description':
        'Resume one or more torrents and wait up to 5x1s for qBittorrent to settle.',
    'destructive': false,
    'inputSchema': {
      'type': 'object',
      'required': ['hashes'],
      'additionalProperties': false,
      'properties': {
        'hashes': {
          'type': 'array',
          'minItems': 1,
          'items': {'type': 'string', 'minLength': 1},
        },
      },
    },
  },
  {
    'name': 'torrents.delete',
    'description':
        'Two-step bulk torrent deletion with files. Step 1 returns a plan and confirmToken; step 2 supplies confirmToken and seedingAction.',
    'destructive': true,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'hashes': {
          'type': 'array',
          'minItems': 1,
          'items': {'type': 'string', 'minLength': 1},
        },
        'confirmToken': {'type': 'string'},
        'seedingAction': {
          'type': 'string',
          'enum': ['keepBelowThreshold', 'deleteAll'],
        },
      },
    },
  },
  {
    'name': 'torrents.remove',
    'description':
        'Two-step single torrent removal with explicit deleteFiles flag. Warns only when status.isSeeding and seedingTime < minimum.',
    'destructive': true,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'hash': {'type': 'string', 'minLength': 1},
        'deleteFiles': {'type': 'boolean'},
        'confirmToken': {'type': 'string'},
      },
    },
  },
  {
    'name': 'queue.remove',
    'description':
        'Two-step removal of a Radarr/Sonarr queue item with explicit removeFromClient, blocklist, and skipRedownload flags.',
    'destructive': true,
    'inputSchema': {
      'type': 'object',
      'additionalProperties': false,
      'properties': {
        'id': {'type': 'integer'},
        'instanceId': {'type': 'string', 'minLength': 1},
        'removeFromClient': {'type': 'boolean'},
        'blocklist': {'type': 'boolean'},
        'skipRedownload': {'type': 'boolean'},
        'confirmToken': {'type': 'string'},
      },
    },
  },
];
