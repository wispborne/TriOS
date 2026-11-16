// The live session of the trios-smoke skill. Start it with:
//
//   bash .claude/skills/trios-smoke/scripts/smoke.sh live <sandbox>

import 'support/live_server.dart';
import 'support/smoke.dart';

void main() {
  smokeTest(
    'live session',
    serveLiveCommands,
    timeout: const Duration(hours: 12),
  );
}
