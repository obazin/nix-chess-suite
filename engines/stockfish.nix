{ lib, stdenv, buildPackages, mkEngine, fetchFromGitHub, fetchurl }:

let
  # A single net, embedded via incbin. The exact filename is the source of
  # truth in src/evaluate.h:
  #   #define EvalFileDefaultName "nn-6abd563d6cfa.nnue"
  # Pinned as its own fetchurl and copied into src/ before the build via
  # mkEngine's evalFile mechanism, so scripts/net.sh (run by the `net`
  # prerequisite of `build`) finds it already present, validates the sha256
  # embedded in the filename, and skips the network fetch entirely — which
  # the Nix sandbox forbids anyway. Same approach nixpkgs' own stockfish
  # derivation uses.
  netFile = "nn-6abd563d6cfa.nnue";
  net = fetchurl {
    name = netFile;
    url = "https://tests.stockfishchess.org/api/nn/${netFile}";
    hash = "sha256-ar1WPWz6/9DWSMIb/QQXqQmEkH6oJMRc8h2m0hGnCN8=";
  };

  # The development build stockfish-dev-20261208-feb944e2. Stockfish 19 hangs
  # on rare positions, its late-move-reduction extensions chaining down to
  # MAX_PLY (official-stockfish/Stockfish#7156); the fix, 1548538ede, is on
  # master after sf_19 and in no release yet. The first release holding it
  # takes the pin back to `rev = "sf_${version}"`.
  devRev = "feb944e2d7a5549e46a7fa741422e2729b4be706";
  devSha = builtins.substring 0 8 devRev;
  devDate = "20261208";

  # Stockfish's Makefile has a proper arch matrix; feed it the right target
  # rather than letting mkEngine's blanket arch-flag sed loose on it.
  arch =
    if stdenv.hostPlatform.isDarwin && stdenv.hostPlatform.isAarch64 then "apple-silicon"
    else if stdenv.hostPlatform.isx86_64 then "x86-64"
    else if stdenv.hostPlatform.isAarch64 then "armv8"
    else "general-64";
in
mkEngine rec {
  pname = "stockfish";
  version = "19-unstable-2026-12-08";

  src = fetchFromGitHub {
    owner = "official-stockfish";
    repo = "Stockfish";
    rev = devRev;
    hash = "sha256-f2hh2pxKdMk8ZY2RAhWCWszzioyANADgjkT2ANcnq/I=";
  };

  sourceRoot = "source/src";

  # Stockfish owns its codegen flags via ARCH=; the generic sed would corrupt
  # its arch matrix.
  stripArchFlags = false;

  # `build` is the plain (non-PGO) target. The PGO target here is
  # `profile-build`, which we deliberately avoid: it works natively but breaks
  # under cross-compilation, and correctness matters more than peak nps.
  makeTarget = "build";
  # The Makefile reads GIT_SHA and GIT_DATE from git, which the source
  # tarball lacks; given here, the engine names itself
  # "Stockfish dev-20261208-feb944e2" rather than "dev-<build date>".
  makeFlags = [ "ARCH=${arch}" "GIT_SHA=${devSha}" "GIT_DATE=${devDate}" ];

  binaries = [ "stockfish" ];

  evalFile = net;
  evalFileName = netFile;

  # Beyond the uciok handshake, drive a real search: a build with a missing or
  # broken net typically answers uciok and then dies on `go`. Require a
  # bestmove back to prove the embedded net actually loaded.
  installCheckPhase = ''
    runHook preInstallCheck
    emu="${stdenv.hostPlatform.emulator buildPackages}"
    bin="$out/bin/${pname}${stdenv.hostPlatform.extensions.executable}"
    out_txt=$( { printf 'uci\nisready\nposition startpos\ngo depth 12\n'; sleep 3; printf 'quit\n'; } \
      | $emu "$bin" | tr -d '\r')
    echo "$out_txt" | grep -q uciok || {
      echo "FAIL: ${pname} did not answer 'uciok'" >&2; echo "$out_txt" >&2; exit 1; }
    echo "$out_txt" | grep -q '^bestmove' || {
      echo "FAIL: ${pname} produced no bestmove (NNUE net likely not loaded)" >&2
      echo "$out_txt" >&2; exit 1; }
    echo "ok: ${pname} speaks UCI and searches (net loaded)"
    runHook postInstallCheck
  '';

  meta = with lib; {
    description = "Stockfish (development build dev-20261208-feb944e2), the strongest open-source UCI chess engine, NNUE-based";
    homepage = "https://stockfishchess.org/";
    # Copying.txt is the verbatim GPLv3 text; every source header (e.g.
    # src/types.h) reads "version 3 of the License, or (at your option) any
    # later version", i.e. GPL-3.0-or-later. The net in
    # official-stockfish/networks is distributed under the same GPLv3.
    license = licenses.gpl3Plus;
    maintainers = [ ];
  };
}
