export 'credential_vault_store_stub.dart'
    if (dart.library.io) 'credential_vault_store_io.dart'
    if (dart.library.html) 'credential_vault_store_web.dart';
