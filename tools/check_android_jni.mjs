import assert from 'node:assert/strict';
import {readFile, stat} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';

// Run after an optimized release build. Dart JNI lookups are invisible to R8,
// so a successful APK compilation alone cannot validate these class names.
const configUrl = new URL('../.dart_tool/package_config.json', import.meta.url);
const config = JSON.parse(await readFile(configUrl, 'utf8'));
// AGP 9 writes a partitioned mapping to outputs; its older mapping.txt can be
// left behind. Prefer the newest plaintext map, including the task's output.
const candidates = await Promise.all([
  '../build/app/intermediates/mapping/release/minifyReleaseWithR8/mapping.txt',
  '../build/app/outputs/mapping/release/mapping.txt',
].map(async (path) => {
  const url = new URL(path, import.meta.url);
  try { return {url, modified: (await stat(url)).mtimeMs}; }
  catch (error) { if (error.code === 'ENOENT') return null; throw error; }
}));
const latest = candidates.filter(Boolean).sort((a, b) => b.modified - a.modified)[0];
assert(latest, 'Build an optimized release APK before checking JNI mappings.');
const mapping = await readFile(latest.url, 'utf8');
const seeds = await readFile(new URL('../build/app/outputs/mapping/release/seeds.txt', import.meta.url), 'utf8');
const classes = new Map([...mapping.matchAll(/^([^\s]+) -> ([^\s]+):$/gm)]
  .map((match) => [match[1], match[2]]));
const targets = new Set();
for (const [name, files] of [
  ['jni', ['lib/src/kotlin.dart', 'lib/src/jimplementer.dart']],
  ['shared_preferences_android', ['lib/src/messages.g.dart', 'lib/src/messages.g.jni.dart', 'lib/src/messages_async.g.dart', 'lib/src/messages_async.g.jni.dart']],
]) {
  const pkg = config.packages.find((entry) => entry.name === name);
  assert(pkg, `Missing package ${name}`);
  const root = new URL(pkg.rootUri.endsWith('/') ? pkg.rootUri : `${pkg.rootUri}/`, configUrl);
  for (const file of files) {
    const source = await readFile(fileURLToPath(new URL(file, root)), 'utf8');
    for (const match of source.matchAll(/JClass\.forName\(\s*r?['"]([^'"]+)['"]/g)) {
      if (!match[1].startsWith('java/')) targets.add(match[1].replaceAll('/', '.'));
    }
    for (const match of source.matchAll(/L(kotlin\/[^;\s'"()]+);/g)) {
      targets.add(match[1].replaceAll('/', '.'));
    }
  }
}
for (const target of targets) {
  assert.equal(classes.get(target), target,
    `JNI class ${target} is missing or renamed to ${classes.get(target)}. Add an R8 keep rule.`);
}
for (const [target, field] of [['kotlin.Result', 'value'], ['kotlin.Result$Failure', 'exception'], ['kotlin.Unit', 'INSTANCE']]) {
  const start = mapping.indexOf(`\n${target} -> ${target}:`);
  assert(start >= 0, `JNI class ${target} is absent from the release mapping.`);
  const rest = mapping.slice(start + 1);
  const end = rest.slice(1).search(/\n[^\s#]/);
  const block = end < 0 ? rest : rest.slice(0, end + 1);
  // R8 9 omits fields with an identity mapping. Seeds prove the field is kept;
  // when a field mapping is present, also require its original name.
  assert(seeds.split(/\r?\n/).some((line) => line.startsWith(`${target}: `) && line.endsWith(` ${field}`)),
    `JNI field ${target}.${field} is not retained by the release keep rules.`);
  const fieldLine = block.split(/\r?\n/).find((line) => line.includes(` ${field} -> `));
  if (fieldLine) assert(fieldLine.endsWith(` -> ${field}`), `JNI field ${target}.${field} was renamed.`);
}
console.log(`PASS ${targets.size} Dart JNI class lookups and Kotlin runtime fields retained in release mapping.`);
