// Read a build profile from eas.json the way the EAS command line does.
//   build-env.cjs patch EAS_JSON PROFILE               sign with local credentials (same edit as build-ios.yml)
//   build-env.cjs environment EAS_JSON PROFILE         name of Expo's variable set for the profile
//   build-env.cjs exports EAS_JSON PROFILE STORED_ENV  the build's variables as shell exports
const fs = require('fs');
const [mode, file, name, storedFile] = process.argv.slice(2);
const config = JSON.parse(fs.readFileSync(file, 'utf8'));

function resolve(profileName, seen = []) {
  const raw = config.build[profileName];
  if (!raw || seen.includes(profileName)) throw new Error(`eas.json has no usable profile ${profileName}`);
  const base = raw.extends ? resolve(raw.extends, [...seen, profileName]) : {};
  return {
    ...base, ...raw,
    env: { ...base.env, ...raw.env },
    ios: { ...base.ios, ...raw.ios, env: { ...base.ios?.env, ...raw.ios?.env } },
  };
}

const profile = resolve(name);
if (mode === 'patch') {
  const own = config.build[name];
  own.credentialsSource = 'local';
  own.ios = { ...own.ios, credentialsSource: 'local' };
  fs.writeFileSync(file, JSON.stringify(config, null, 2) + '\n');
} else if (mode === 'environment') {
  const internal = profile.distribution === 'internal';
  console.log(profile.environment ?? (profile.developmentClient ? 'development' : internal ? 'preview' : 'production'));
} else if (mode === 'exports') {
  const env = {};
  for (const line of fs.readFileSync(storedFile, 'utf8').split('\n')) {
    const m = line.match(/^([A-Za-z_]\w*)=(.*)$/);
    if (!m) continue;
    const quoted = m[2].match(/^(["'])(.*)\1$/);
    env[m[1]] = quoted ? quoted[2] : m[2];
  }
  Object.assign(env, profile.env, profile.ios.env);
  for (const key of ['APP_RELEASE_STAMP', 'EXPO_PUBLIC_RELEASE_STAMP', 'APP_RELEASE_SOURCE_REVISION'])
    env[key] = process.env[key] ?? '';
  Object.assign(env, {
    EAS_BUILD: 'true', EAS_BUILD_PLATFORM: 'ios', EAS_BUILD_PROFILE: name, EAS_NO_VCS: '1',
    CI: '1', EXPO_USE_PRECOMPILED_MODULES: '0',
  });
  for (const [key, value] of Object.entries(env))
    console.log(`export ${key}='${String(value).replaceAll("'", "'\\''")}'`);
} else throw new Error(`unknown mode ${mode}`);
