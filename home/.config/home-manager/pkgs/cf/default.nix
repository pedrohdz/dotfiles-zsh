{ lib, stdenv, buildNpmPackage, fetchurl, nodejs_22, jq, autoPatchelfHook }:

# Cloudflare's unified CLI (technical preview). Not in nixpkgs yet; packaged
# from the prebuilt npm tarball.
#
# To bump the version:
#   1. Update `version` and `src.hash` (the tarball's `dist.integrity` from
#      https://registry.npmjs.org/cf/<version>).
#   2. Regenerate package-lock.json from the tarball's package.json with
#      devDependencies and scripts removed (as postPatch does):
#        jq 'del(.devDependencies, .scripts)' package/package.json > package.json
#        npm install --package-lock-only --ignore-scripts
#   3. Set npmDepsHash to lib.fakeHash, build, and copy the hash from the error.
buildNpmPackage (finalAttrs: {
  pname = "cf";
  version = "1.4.0";
  nodejs = nodejs_22;

  src = fetchurl {
    url = "https://registry.npmjs.org/cf/-/cf-${finalAttrs.version}.tgz";
    hash = "sha512-GTnhtXyZ8DxHu0Gm7Y1sR+Aqu40M8v1ywq1S6VYVAwMq4lx2+Sjqa7r/y89W63IOspZ25RwDqnE0j2/rv0Shxg==";
  };

  # The tarball ships dist/ prebuilt and no lockfile. Its devDependencies are
  # only for building dist/ (one is a pkg.pr.new URL), so drop them to match
  # the lockfile generated here. jq is called by path: the npm deps fetcher
  # runs postPatch too, without nativeBuildInputs.
  postPatch = ''
    ${lib.getExe jq} 'del(.devDependencies, .scripts)' package.json > package.json.new
    mv package.json.new package.json
    cp ${./package-lock.json} package-lock.json
  '';

  npmDepsHash = "sha256-4ARAFzMyelAVN5qsyLC/YLJo8NnEVfucesGsTdoM7Zw=";
  dontNpmBuild = true;

  # workerd (via miniflare) and sharp ship prebuilt glibc binaries.
  nativeBuildInputs = lib.optionals stdenv.hostPlatform.isLinux [ autoPatchelfHook ];
  buildInputs = lib.optionals stdenv.hostPlatform.isLinux [ stdenv.cc.cc.lib ];

  meta = {
    description = "Cloudflare's unified CLI (technical preview)";
    homepage = "https://github.com/cloudflare/cf";
    license = with lib.licenses; [ mit asl20 ];
    platforms = [ "x86_64-linux" "aarch64-linux" "x86_64-darwin" "aarch64-darwin" ];
    mainProgram = "cf";
  };
})
