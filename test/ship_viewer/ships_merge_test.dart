import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:trios/models/mod.dart';
import 'package:trios/models/mod_info.dart';
import 'package:trios/models/mod_variant.dart';
import 'package:trios/models/version.dart';
import 'package:trios/ship_viewer/models/ship.dart';
import 'package:trios/ship_viewer/models/ships_cache_payload.dart';
import 'package:trios/ship_viewer/ship_manager.dart';
import 'package:path/path.dart' as p;
import 'package:trios/trios/app_state.dart';
import 'package:trios/utils/game_data_merge.dart';
import 'package:trios/utils/game_file_resolver.dart';
import 'package:trios/viewer_cache/graphics_index_manager.dart';

import '../riverpod_test_helpers.dart';

/// Stands in for the real scanner so tests can hand it fixed raw data.
class _FakeShipListNotifier extends ShipListNotifier {
  _FakeShipListNotifier(this.payloads);

  final List<ShipsCachePayload> payloads;

  @override
  Stream<List<ShipsCachePayload>> build() => Stream.value(payloads);
}

ModVariant _variant(String name) => ModVariant(
  modInfo: ModInfo(
    id: name.toLowerCase().replaceAll(' ', '_'),
    name: name,
    version: Version.parse('1.0.0'),
  ),
  versionCheckerInfo: null,
  modFolder: Directory('mods/$name'),
  hasNonBrickedModInfo: true,
  gameCoreFolder: Directory('core'),
);

Mod _mod(ModVariant variant, {bool enabled = true}) => Mod(
  id: variant.modInfo.id,
  isEnabledInGame: enabled,
  modVariants: [variant],
);

ShipsCachePayload _payload({
  required String sourceKey,
  List<Map<String, dynamic>> rows = const [],
  Map<String, Map<String, dynamic>> shipFiles = const {},
  Map<String, Map<String, dynamic>> skinFiles = const {},
  String? csvFilePath,
}) => ShipsCachePayload(
  sourceKey: sourceKey,
  csvFilePath: csvFilePath,
  moduleVariants: const {},
  hullIdMap: const {},
  rawDataBytes: encodeShipsRawData(
    ShipsRawData(rows: rows, shipFiles: shipFiles, skinFiles: skinFiles),
  ),
);

/// A source that ships the given images, spelled as they are on disk.
GameFileSource _source(String folder, List<String> imageFiles) =>
    GameFileSource(
      folderPath: folder,
      imageFiles: {for (final file in imageFiles) file.toLowerCase(): file},
    );

/// The path the resolver builds for an image in [folder]. The resolver hands
/// back absolute paths, and these test folders are relative.
String _imageIn(String folder, String relativePath) =>
    p.normalize(File(p.join(folder, relativePath)).absolute.path);

Future<List<Ship>> _build({
  required List<ShipsCachePayload> payloads,
  required List<Mod> mods,
  List<GameFileSource> imageSources = const [],
  bool onlyEnabledMods = false,
}) async {
  final container = createTestContainer(
    overrides: [
      shipSourcesProvider.overrideWith(() => _FakeShipListNotifier(payloads)),
      AppState.mods.overrideWithValue(mods),
      gameFileResolverProvider.overrideWith(
        (ref, _) => GameFileResolver(imageSources),
      ),
    ],
  );

  await awaitFirstValue(container, shipSourcesProvider);
  return container.read(shipListNotifierProvider(onlyEnabledMods)).value ??
      const [];
}

Ship? _byId(List<Ship> ships, String id) =>
    ships.where((s) => s.id == id).firstOrNull;

void main() {
  group('shipListNotifierProvider', () {
    test(
      'two mods listing the same built-in hullmod only show it once',
      () async {
        final resprite = _variant('Resprite');
        final ships = await _build(
          payloads: [
            _payload(
              sourceKey: kVanillaSourceKey,
              rows: [
                {'id': 'paragon', 'name': 'Paragon', 'hitpoints': 18000},
              ],
              shipFiles: {
                'paragon.ship': {
                  'hullId': 'paragon',
                  'spriteName': 'graphics/ships/paragon.png',
                  'builtInMods': ['advancedshieldstabilizer'],
                  'builtInWings': ['talon_wing', 'talon_wing'],
                },
              },
            ),
            _payload(
              sourceKey: resprite.smolId,
              shipFiles: {
                'paragon.ship': {
                  'hullId': 'paragon',
                  'spriteName': 'graphics/ships/paragon_resprite.png',
                  'builtInMods': ['advancedshieldstabilizer', 'targetingunit'],
                },
              },
            ),
          ],
          mods: [_mod(resprite)],
        );

        final paragon = _byId(ships, 'paragon')!;
        expect(paragon.builtInMods, [
          'advancedshieldstabilizer',
          'targetingunit',
        ]);
        expect(paragon.builtInWings, [
          'talon_wing',
          'talon_wing',
        ], reason: 'a repeated wing is a second bay, so it is left alone');
      },
    );

    test('a disabled mod does not override a vanilla ship when the toggle is '
        'on', () async {
      final rebalance = _variant('Rebalance');
      final payloads = [
        _payload(
          sourceKey: kVanillaSourceKey,
          rows: [
            {'id': 'onslaught', 'name': 'Onslaught', 'hitpoints': 20000},
          ],
          shipFiles: {
            'onslaught.ship': {
              'hullId': 'onslaught',
              'spriteName': 'graphics/ships/onslaught.png',
            },
          },
        ),
        _payload(
          sourceKey: rebalance.smolId,
          rows: [
            {'id': 'onslaught', 'name': 'Onslaught', 'hitpoints': 99000},
          ],
          shipFiles: {
            'onslaught.ship': {
              'hullId': 'onslaught',
              'spriteName': 'graphics/ships/onslaught_redrawn.png',
            },
          },
        ),
      ];
      final mods = [_mod(rebalance, enabled: false)];

      final withToggleOff = await _build(payloads: payloads, mods: mods);
      final withToggleOn = await _build(
        payloads: payloads,
        mods: mods,
        onlyEnabledMods: true,
      );

      expect(
        _byId(withToggleOff, 'onslaught')!.hitpoints,
        99000,
        reason: 'the toggle is off, so every installed mod still counts',
      );
      final onslaught = _byId(withToggleOn, 'onslaught')!;
      expect(onslaught.hitpoints, 20000);
      expect(onslaught.spriteName, 'graphics/ships/onslaught.png');
      expect(onslaught.modVariant, isNull, reason: 'vanilla supplies the row');
    });

    test(
      'a ship only a disabled mod adds disappears when the toggle is on',
      () async {
        final adder = _variant('Adder');
        final ships = await _build(
          payloads: [
            _payload(
              sourceKey: adder.smolId,
              rows: [
                {'id': 'newship', 'name': 'New Ship', 'hitpoints': 500},
              ],
              shipFiles: {
                'newship.ship': {
                  'hullId': 'newship',
                  'spriteName': 'graphics/ships/newship.png',
                },
              },
            ),
          ],
          mods: [_mod(adder, enabled: false)],
          onlyEnabledMods: true,
        );

        expect(_byId(ships, 'newship'), isNull);
      },
    );

    test('a mod\'s rebalanced row beats vanilla\'s', () async {
      final rebalance = _variant('Rebalance');

      final ships = await _build(
        payloads: [
          _payload(
            sourceKey: kVanillaSourceKey,
            rows: [
              {'id': 'onslaught', 'name': 'Onslaught', 'hitpoints': 20000},
            ],
            shipFiles: {
              'onslaught.ship': {
                'hullId': 'onslaught',
                'spriteName': 'graphics/ships/onslaught.png',
              },
            },
          ),
          _payload(
            sourceKey: rebalance.smolId,
            rows: [
              {'id': 'onslaught', 'name': 'Onslaught', 'hitpoints': 99000},
            ],
          ),
        ],
        mods: [_mod(rebalance)],
        imageSources: [
          _source('mods/Rebalance', const []),
          _source('core', const ['graphics/ships/onslaught.png']),
        ],
      );

      final onslaught = _byId(ships, 'onslaught')!;
      expect(onslaught.hitpoints, 99000);
      expect(
        onslaught.spriteFile,
        _imageIn('core', 'graphics/ships/onslaught.png'),
        reason: 'the hull shape is still paired in from vanilla',
      );
      expect(onslaught.modVariant?.modInfo.name, 'Rebalance');
    });

    test('a row with no .ship file is kept, not dropped', () async {
      final ships = await _build(
        payloads: [
          _payload(
            sourceKey: kVanillaSourceKey,
            rows: [
              {'id': 'bar', 'name': 'Bar', 'hitpoints': 1000},
            ],
          ),
        ],
        mods: const [],
      );

      final bar = _byId(ships, 'bar');
      expect(
        bar,
        isNotNull,
        reason: 'the game drops this row; a viewer shows it',
      );
      expect(bar!.hitpoints, 1000);
      expect(bar.spriteFile, isNull);
    });

    test('a skin resolves against a base hull from another mod', () async {
      final skinner = _variant('Z-skinner');

      final ships = await _build(
        payloads: [
          _payload(
            sourceKey: kVanillaSourceKey,
            rows: [
              {'id': 'lasher', 'name': 'Lasher', 'hitpoints': 3000},
            ],
            shipFiles: {
              'lasher.ship': {
                'hullId': 'lasher',
                'spriteName': 'graphics/ships/lasher.png',
              },
            },
          ),
          _payload(
            sourceKey: skinner.smolId,
            skinFiles: {
              'lasher_pirate.skin': {
                'baseHullId': 'lasher',
                'skinHullId': 'lasher_pirate',
                'hullName': 'Lasher (Pirate)',
                'spriteName': 'graphics/ships/lasher_pirate.png',
              },
            },
          ),
        ],
        mods: [_mod(skinner)],
        imageSources: [
          _source('mods/Z-skinner', const ['graphics/ships/lasher_pirate.png']),
          _source('core', const ['graphics/ships/lasher.png']),
        ],
      );

      final skin = _byId(ships, 'lasher_pirate');
      expect(skin, isNotNull);
      expect(skin!.name, 'Lasher (Pirate)');
      expect(skin.isSkin, isTrue);
      expect(skin.hitpoints, 3000, reason: 'inherited from the base hull');
      expect(
        skin.spriteFile,
        _imageIn('mods/Z-skinner', 'graphics/ships/lasher_pirate.png'),
      );
      expect(skin.modVariant?.modInfo.name, 'Z-skinner');
    });

    test(
      'a skin of a skin resolves whatever order the files arrive in',
      () async {
        final skinner = _variant('Skinner');

        final ships = await _build(
          payloads: [
            _payload(
              sourceKey: kVanillaSourceKey,
              rows: [
                {'id': 'lasher', 'name': 'Lasher', 'hitpoints': 3000},
              ],
              shipFiles: {
                'lasher.ship': {'hullId': 'lasher'},
              },
            ),
            _payload(
              sourceKey: skinner.smolId,
              skinFiles: {
                // Listed before the skin it depends on.
                'z_second.skin': {
                  'baseHullId': 'lasher_pirate',
                  'skinHullId': 'lasher_pirate_elite',
                  'hullName': 'Elite Pirate Lasher',
                },
                'a_first.skin': {
                  'baseHullId': 'lasher',
                  'skinHullId': 'lasher_pirate',
                  'hullName': 'Pirate Lasher',
                },
              },
            ),
          ],
          mods: [_mod(skinner)],
        );

        expect(_byId(ships, 'lasher_pirate'), isNotNull);
        expect(
          _byId(ships, 'lasher_pirate_elite')?.name,
          'Elite Pirate Lasher',
        );
      },
    );

    test(
      'a mod that ships only art wins the image for a vanilla ship',
      () async {
        // No rows, no .ship files — just a replacement picture. It has no ships
        // payload at all, only an entry in the image index.
        final artPack = _variant('Art Pack');

        final ships = await _build(
          payloads: [
            _payload(
              sourceKey: kVanillaSourceKey,
              rows: [
                {'id': 'lasher', 'name': 'Lasher', 'hitpoints': 3000},
              ],
              shipFiles: {
                'lasher.ship': {
                  'hullId': 'lasher',
                  'spriteName': 'graphics/ships/lasher.png',
                },
              },
            ),
          ],
          mods: [_mod(artPack)],
          imageSources: [
            _source('mods/Art Pack', const ['graphics/ships/lasher.png']),
            _source('core', const ['graphics/ships/lasher.png']),
          ],
        );

        expect(
          _byId(ships, 'lasher')?.spriteFile,
          _imageIn('mods/Art Pack', 'graphics/ships/lasher.png'),
          reason: 'the art pack has the file, so its copy is the one shown',
        );
      },
    );

    test('every mod that changes a hull offers its own files', () async {
      final resprite = _variant('Resprite');

      final ships = await _build(
        payloads: [
          _payload(
            sourceKey: kVanillaSourceKey,
            rows: [
              {'id': 'paragon', 'name': 'Paragon', 'hitpoints': 18000},
            ],
            shipFiles: {
              'paragon.ship': {
                'hullId': 'paragon',
                '_dataFile': 'core/data/hulls/paragon.ship',
                'spriteName': 'graphics/ships/paragon.png',
              },
            },
            csvFilePath: 'core/data/hulls/ship_data.csv',
          ),
          _payload(
            sourceKey: resprite.smolId,
            rows: [
              {'id': 'paragon', 'name': 'Paragon', 'hitpoints': 20000},
            ],
            shipFiles: {
              'paragon.ship': {
                'hullId': 'paragon',
                '_dataFile': 'mods/Resprite/data/hulls/paragon.ship',
                'spriteName': 'graphics/ships/paragon_resprite.png',
              },
            },
            csvFilePath: 'mods/Resprite/data/hulls/ship_data.csv',
          ),
        ],
        mods: [_mod(resprite)],
      );

      final paragon = _byId(ships, 'paragon')!;
      expect(paragon.dataFiles.map((f) => f.modName).toList(), [
        'Resprite',
        'Vanilla',
      ]);
      expect(
        paragon.dataFiles.last.file.path,
        'core/data/hulls/paragon.ship',
        reason: "vanilla's own .ship is still there to open",
      );
      expect(paragon.csvFiles.map((f) => f.modName).toList(), [
        'Resprite',
        'Vanilla',
      ]);
    });

    test('a skin lists every mod that ships a copy of it', () async {
      final tweaker = _variant('Skin Tweaker');

      final ships = await _build(
        payloads: [
          _payload(
            sourceKey: kVanillaSourceKey,
            rows: [
              {'id': 'lasher', 'name': 'Lasher'},
            ],
            shipFiles: {
              'lasher.ship': {
                'hullId': 'lasher',
                '_dataFile': 'core/data/hulls/lasher.ship',
              },
            },
            skinFiles: {
              'lasher_pirates.skin': {
                'baseHullId': 'lasher',
                'skinHullId': 'lasher_pirates',
                '_dataFile': 'core/data/hulls/skins/lasher_pirates.skin',
              },
            },
            csvFilePath: 'core/data/hulls/ship_data.csv',
          ),
          _payload(
            sourceKey: tweaker.smolId,
            skinFiles: {
              'lasher_pirates.skin': {
                'baseHullId': 'lasher',
                'skinHullId': 'lasher_pirates',
                '_dataFile':
                    'mods/Skin Tweaker/data/hulls/skins/lasher_pirates.skin',
              },
            },
          ),
        ],
        mods: [_mod(tweaker)],
      );

      final skin = _byId(ships, 'lasher_pirates')!;
      expect(skin.dataFiles.map((f) => f.modName).toList(), [
        'Skin Tweaker',
        'Vanilla',
      ]);
      expect(skin.csvFiles.map((f) => f.modName).toList(), [
        'Vanilla',
      ], reason: "a skin has no row of its own, so it borrows the base hull's");
    });

    group('which mod a skin belongs to', () {
      /// Vanilla's Afflictor and its pirate skin.
      ShipsCachePayload vanillaAfflictor() => _payload(
        sourceKey: kVanillaSourceKey,
        rows: [
          {'id': 'afflictor', 'name': 'Afflictor', 'hitpoints': 2500},
        ],
        shipFiles: {
          'afflictor.ship': {
            'hullId': 'afflictor',
            'spriteName': 'graphics/ships/afflictor/afflictor.png',
          },
        },
        skinFiles: {
          'afflictor_d_pirates.skin': {
            'baseHullId': 'afflictor',
            'skinHullId': 'afflictor_d_pirates',
            'hullName': 'Afflictor (P)',
            'ordnancePoints': 40,
            'spriteName': 'graphics/ships/afflictor/afflictor_d_pirates.png',
          },
        },
      );

      test('a vanilla skin stays vanilla when a mod only changes its sprite '
          '(PMMMVE and the Afflictor (P))', () async {
        final pmmmve = _variant('PMMMVE');

        final ships = await _build(
          payloads: [
            vanillaAfflictor(),
            // PMMMVE's copy of the file only swaps the picture.
            _payload(
              sourceKey: pmmmve.smolId,
              skinFiles: {
                'afflictor_d_pirates.skin': {
                  'baseHullId': 'afflictor',
                  'skinHullId': 'afflictor_d_pirates',
                  'spriteName': 'graphics/ships/phase/pmm_afflictor_p.png',
                },
              },
            ),
          ],
          mods: [_mod(pmmmve)],
        );

        final skin = _byId(ships, 'afflictor_d_pirates')!;
        expect(skin.modVariant, isNull, reason: 'vanilla supplies the skin');
        expect(skin.name, 'Afflictor (P)');
        expect(skin.ordnancePoints, 40, reason: "vanilla's values are kept");
        expect(
          skin.spriteName,
          'graphics/ships/phase/pmm_afflictor_p.png',
          reason: "the mod's picture is still the one used",
        );
        expect(skin.spriteModVariant?.modInfo.name, 'PMMMVE');

        final sources = skin.modSources!;
        expect(sources.statsWinner, 'Vanilla');
        expect(sources.fileWinner, 'PMMMVE');
      });

      test('a vanilla skin stays vanilla when a mod replaces its base hull\'s '
          'row', () async {
        final rebalance = _variant('Rebalance');

        final ships = await _build(
          payloads: [
            vanillaAfflictor(),
            _payload(
              sourceKey: rebalance.smolId,
              rows: [
                {'id': 'afflictor', 'name': 'Afflictor', 'hitpoints': 9000},
              ],
            ),
          ],
          mods: [_mod(rebalance)],
        );

        expect(
          _byId(ships, 'afflictor')!.modVariant?.modInfo.name,
          'Rebalance',
        );
        final skin = _byId(ships, 'afflictor_d_pirates')!;
        expect(skin.hitpoints, 9000, reason: "the base hull's stats are used");
        expect(skin.modVariant, isNull, reason: 'vanilla supplies the skin');
      });

      test('a mod\'s skin changed by a second mod still belongs to the first '
          'mod in load order', () async {
        final first = _variant('A-skins');
        final second = _variant('Z-tweaks');

        final ships = await _build(
          payloads: [
            _payload(
              sourceKey: kVanillaSourceKey,
              rows: [
                {'id': 'lasher', 'name': 'Lasher'},
              ],
              shipFiles: {
                'lasher.ship': {'hullId': 'lasher'},
              },
            ),
            _payload(
              sourceKey: first.smolId,
              skinFiles: {
                'lasher_red.skin': {
                  'baseHullId': 'lasher',
                  'skinHullId': 'lasher_red',
                  'hullName': 'Red Lasher',
                },
              },
            ),
            _payload(
              sourceKey: second.smolId,
              skinFiles: {
                'lasher_red.skin': {
                  'baseHullId': 'lasher',
                  'skinHullId': 'lasher_red',
                  'spriteName': 'graphics/ships/lasher_red_tweaked.png',
                },
              },
            ),
          ],
          mods: [_mod(second), _mod(first)],
        );

        final skin = _byId(ships, 'lasher_red')!;
        expect(skin.modVariant?.modInfo.name, 'A-skins');
        expect(skin.spriteModVariant?.modInfo.name, 'Z-tweaks');
        expect(skin.modSources!.statsWinner, 'A-skins');
        expect(skin.modSources!.fileWinner, 'Z-tweaks');
      });
    });
  });

  group('crew salary and parts per d-mod', () {
    /// Vanilla with one frigate hull, its row as the scanner reads it (blank
    /// cells are null), plus any [skins].
    Future<List<Ship>> buildWith({
      Map<String, dynamic> row = const {},
      Map<String, Map<String, dynamic>> skins = const {},
    }) => _build(
      payloads: [
        _payload(
          sourceKey: kVanillaSourceKey,
          rows: [
            {
              'id': 'wolf',
              'name': 'Wolf',
              'min crew': 15,
              'supplies/mo': 5,
              'base value': 12000,
              'salary': null,
              'salmult': null,
              'parts/dmod': null,
              ...row,
            },
          ],
          shipFiles: {
            'wolf.ship': {
              'hullId': 'wolf',
              'hullSize': 'FRIGATE',
              'spriteName': 'graphics/ships/wolf.png',
            },
          },
          skinFiles: skins,
        ),
      ],
      mods: const [],
    );

    Map<String, Map<String, dynamic>> skin(Map<String, dynamic> fields) => {
      'wolf_test.skin': {
        'baseHullId': 'wolf',
        'skinHullId': 'wolf_test',
        ...fields,
      },
    };

    test('blank columns are calculated from the .ship hull size', () async {
      final wolf = _byId(await buildWith(), 'wolf')!;
      expect(wolf.crewSalary!.value, 250);
      expect(wolf.crewSalary!.isCalculated, isTrue);
      expect(wolf.partsPerDmod!.value, 1);
      expect(wolf.partsPerDmod!.isCalculated, isTrue);
    });

    test('a row from before 0.98.5a, without the columns, is calculated', () async {
      final ships = await _build(
        payloads: [
          _payload(
            sourceKey: kVanillaSourceKey,
            rows: [
              {
                'id': 'eagle',
                'min crew': 150,
                'supplies/mo': 20,
                'base value': 100000,
              },
            ],
            shipFiles: {
              'eagle.ship': {'hullId': 'eagle', 'hullSize': 'CRUISER'},
            },
          ),
        ],
        mods: const [],
      );
      final eagle = _byId(ships, 'eagle')!;
      expect(eagle.crewSalary!.value, 1500);
      expect(eagle.partsPerDmod!.value, 7);
    });

    test('filled-in columns are used as they are', () async {
      final wolf = _byId(
        await buildWith(row: {'salary': 400, 'salmult': 2, 'parts/dmod': 3}),
        'wolf',
      )!;
      expect(wolf.crewSalary!.value, 400);
      expect(wolf.crewSalary!.isCalculated, isFalse);
      expect(wolf.salMult, 2);
      expect(wolf.partsPerDmod!.value, 3);
      expect(wolf.partsPerDmod!.isCalculated, isFalse);
    });

    test("a skin that changes nothing keeps the base hull's values", () async {
      final skinned = _byId(
        await buildWith(row: {'salary': 400, 'parts/dmod': 3}, skins: skin({})),
        'wolf_test',
      )!;
      expect(skinned.crewSalary!.value, 400);
      expect(skinned.crewSalary!.isCalculated, isFalse);
      expect(skinned.partsPerDmod!.value, 3);
    });

    test("a skin's salary mult works the salary out again", () async {
      final skinned = _byId(
        await buildWith(row: {'salary': 400}, skins: skin({'salMult': 0.5})),
        'wolf_test',
      )!;
      expect(skinned.crewSalary!.value, 125, reason: '50 × 5 × 0.5');
      expect(skinned.crewSalary!.isCalculated, isTrue);
    });

    test("a skin's supplies/month changes supplies and the salary", () async {
      final skinned = _byId(
        await buildWith(
          row: {'salary': 400, 'salmult': 2},
          skins: skin({'suppliesPerMonth': 8}),
        ),
        'wolf_test',
      )!;
      expect(skinned.suppliesMo, 8);
      expect(skinned.salMult, 2, reason: "kept from the base hull's row");
      expect(skinned.crewSalary!.value, 800, reason: '50 × 8 × 2');
    });

    test("a skin's own salary wins", () async {
      final skinned = _byId(
        await buildWith(skins: skin({'salary': 77, 'salMult': 3})),
        'wolf_test',
      )!;
      expect(skinned.crewSalary!.value, 77);
      expect(skinned.crewSalary!.isCalculated, isFalse);
    });

    test("a skin's blank salary counts as not set", () async {
      final skinned = _byId(
        await buildWith(skins: skin({'salary': '', 'salMult': 3})),
        'wolf_test',
      )!;
      expect(skinned.crewSalary!.value, 750, reason: '50 × 5 × 3');
    });

    test("the game's misspelled salaryMult key is ignored, like the game", () async {
      final skinned = _byId(
        await buildWith(skins: skin({'salaryMult': 0.25})),
        'wolf_test',
      )!;
      expect(skinned.crewSalary!.value, 250);
    });

    test("a skin's base value mult works the parts out again", () async {
      final skinned = _byId(
        await buildWith(skins: skin({'baseValueMult': 3})),
        'wolf_test',
      )!;
      expect(skinned.baseValue, 36000);
      expect(skinned.partsPerDmod!.value, 2, reason: '36,000 ÷ 15,000 = 2.4');
      expect(skinned.partsPerDmod!.isCalculated, isTrue);
    });

    test("parts the base hull sets are kept over a skin's base value", () async {
      final skinned = _byId(
        await buildWith(
          row: {'parts/dmod': 5},
          skins: skin({'baseValueMult': 3}),
        ),
        'wolf_test',
      )!;
      expect(skinned.partsPerDmod!.value, 5);
    });

    test("a skin's own parts win", () async {
      final skinned = _byId(
        await buildWith(row: {'parts/dmod': 5}, skins: skin({'parts/dmod': 9})),
        'wolf_test',
      )!;
      expect(skinned.partsPerDmod!.value, 9);
      expect(skinned.partsPerDmod!.isCalculated, isFalse);
    });

    test('a skin that adds the STATION hint hides the parts', () async {
      final skinned = _byId(
        await buildWith(skins: skin({'addHints': ['STATION']})),
        'wolf_test',
      )!;
      expect(skinned.partsPerDmod, isNull);
    });
  });

  group('the ship without other mods\' changes', () {
    final vanillaAfflictor = _payload(
      sourceKey: kVanillaSourceKey,
      rows: [
        {'id': 'afflictor', 'name': 'Afflictor', 'hitpoints': 2500},
      ],
      shipFiles: {
        'afflictor.ship': {
          'hullId': 'afflictor',
          'spriteName': 'graphics/ships/afflictor.png',
        },
      },
      skinFiles: {
        'afflictor_d_pirates.skin': {
          'baseHullId': 'afflictor',
          'skinHullId': 'afflictor_d_pirates',
          'hullName': 'Afflictor (P)',
          'spriteName': 'graphics/ships/afflictor_d_pirates.png',
        },
      },
    );

    /// A ship row and `.ship` file for a hull only [variant] adds.
    ShipsCachePayload modHull(ModVariant variant, String id, int hitpoints) =>
        _payload(
          sourceKey: variant.smolId,
          rows: [
            {'id': id, 'name': id, 'hitpoints': hitpoints},
          ],
          shipFiles: {
            '$id.ship': {'hullId': id, 'spriteName': 'graphics/ships/$id.png'},
          },
        );

    /// Builds every ship from [payloads], then [shipId] again without other
    /// mods' changes. Also says whether it counts as changed, and which
    /// sources the image lookup was limited to.
    Future<_OriginalResult> original(
      List<ShipsCachePayload> payloads,
      List<Mod> mods,
      String shipId,
    ) async {
      final ships = await _build(payloads: payloads, mods: mods);
      final byId = {for (final ship in ships) ship.id: ship};
      final imageSources = <String>[];
      final built = buildOriginalShip(
        ship: byId[shipId]!,
        shipsById: byId,
        payloads: payloads,
        allSources: orderedSources(mods.map((mod) => mod.modVariants.first)),
        resolverFor: (sources) {
          imageSources.addAll(sources.map((s) => s.name));
          return GameFileResolver(const []);
        },
      );
      return _OriginalResult(
        current: byId[shipId]!,
        original: built,
        isChanged: isShipChangedByOtherMods(byId[shipId]!, byId),
        imageSources: imageSources,
      );
    }

    test('a vanilla skin goes back to vanilla\'s sprite', () async {
      final pmmmve = _variant('PMMMVE');
      final result = await original(
        [
          vanillaAfflictor,
          _payload(
            sourceKey: pmmmve.smolId,
            skinFiles: {
              'afflictor_d_pirates.skin': {
                'baseHullId': 'afflictor',
                'skinHullId': 'afflictor_d_pirates',
                'spriteName': 'graphics/ships/pmm_afflictor_p.png',
              },
            },
          ),
        ],
        [_mod(pmmmve)],
        'afflictor_d_pirates',
      );

      expect(result.isChanged, isTrue);
      expect(result.current.spriteName, 'graphics/ships/pmm_afflictor_p.png');
      expect(
        result.original!.spriteName,
        'graphics/ships/afflictor_d_pirates.png',
      );
      expect(result.original!.name, 'Afflictor (P)');
      expect(result.original!.modSources!.fileWinner, 'Vanilla');
      expect(result.imageSources, [
        'Vanilla',
      ], reason: "another mod's art is left out too");
    });

    test('a vanilla hull goes back to vanilla\'s row when a mod replaced it', () async {
      final rebalance = _variant('Rebalance');
      final result = await original(
        [vanillaAfflictor, modHull(rebalance, 'afflictor', 9000)],
        [_mod(rebalance)],
        'afflictor',
      );

      expect(result.isChanged, isTrue);
      expect(result.current.hitpoints, 9000);
      expect(result.original!.hitpoints, 2500);
      expect(result.original!.modVariant, isNull);
    });

    test('a skin on a rebalanced hull uses the hull\'s vanilla stats', () async {
      final rebalance = _variant('Rebalance');
      final result = await original(
        [vanillaAfflictor, modHull(rebalance, 'afflictor', 9000)],
        [_mod(rebalance)],
        'afflictor_d_pirates',
      );

      expect(
        result.isChanged,
        isTrue,
        reason: 'the hull the skin is built on was changed',
      );
      expect(result.current.hitpoints, 9000);
      expect(result.original!.hitpoints, 2500);
    });

    test('a mod\'s own ship that no other mod touches is unchanged', () async {
      final adder = _variant('Adder');
      final result = await original(
        [vanillaAfflictor, modHull(adder, 'newship', 500)],
        [_mod(adder)],
        'newship',
      );

      expect(result.isChanged, isFalse);
      expect(result.original!.hitpoints, 500);
      expect(result.original!.modVariant?.modInfo.name, 'Adder');
      expect(result.imageSources, ['Adder', 'Vanilla']);
    });

    test('a mod\'s ship goes back to its own sprite when a later mod changes '
        'its .ship file', () async {
      final adder = _variant('Adder');
      final resprite = _variant('Z-resprite');
      final result = await original(
        [
          vanillaAfflictor,
          modHull(adder, 'newship', 500),
          _payload(
            sourceKey: resprite.smolId,
            shipFiles: {
              'newship.ship': {
                'hullId': 'newship',
                'spriteName': 'graphics/ships/newship_redrawn.png',
              },
            },
          ),
        ],
        [_mod(adder), _mod(resprite)],
        'newship',
      );

      expect(result.isChanged, isTrue);
      expect(result.current.spriteName, 'graphics/ships/newship_redrawn.png');
      expect(result.original!.spriteName, 'graphics/ships/newship.png');
      expect(result.imageSources, ['Adder', 'Vanilla']);
    });

    test('a mod\'s ship goes back to the row of the mod that added it', () async {
      final adder = _variant('Adder');
      final override = _variant('A-override');
      final result = await original(
        [
          vanillaAfflictor,
          modHull(adder, 'newship', 500),
          _payload(
            sourceKey: override.smolId,
            rows: [
              {'id': 'newship', 'name': 'newship', 'hitpoints': 7000},
            ],
          ),
        ],
        [_mod(adder), _mod(override)],
        'newship',
      );

      // A-override is first in load order, so its row wins and the ship is
      // listed under it. Adder's .ship file says Adder added the ship.
      expect(result.current.hitpoints, 7000);
      expect(result.current.modVariant?.modInfo.name, 'A-override');
      expect(result.isChanged, isTrue);
      expect(result.original!.hitpoints, 500);
      expect(result.original!.modVariant?.modInfo.name, 'Adder');
      expect(result.imageSources, ['Adder', 'Vanilla']);
    });

    test('a mod\'s skin keeps the hull another mod adds', () async {
      final hulls = _variant('Hull Pack');
      final skins = _variant('Skin Pack');
      final bystander = _variant('Bystander');
      final result = await original(
        [
          vanillaAfflictor,
          modHull(hulls, 'raven', 4000),
          modHull(bystander, 'unrelated', 1),
          _payload(
            sourceKey: skins.smolId,
            skinFiles: {
              'raven_red.skin': {
                'baseHullId': 'raven',
                'skinHullId': 'raven_red',
                'hullName': 'Red Raven',
              },
            },
          ),
        ],
        [_mod(hulls), _mod(skins), _mod(bystander)],
        'raven_red',
      );

      expect(result.isChanged, isFalse);
      expect(result.original!.name, 'Red Raven');
      expect(result.original!.hitpoints, 4000);
      expect(result.imageSources, ['Hull Pack', 'Skin Pack', 'Vanilla']);
    });
  });
}

/// What [buildOriginalShip] gave back, next to the ship as it is now.
class _OriginalResult {
  final Ship current;
  final Ship? original;
  final bool isChanged;
  final List<String> imageSources;

  const _OriginalResult({
    required this.current,
    required this.original,
    required this.isChanged,
    required this.imageSources,
  });
}
