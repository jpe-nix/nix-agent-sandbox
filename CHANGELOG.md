# Changelog

## [1.50.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.49.0...v1.50.0) (2027-01-02)


### Features

* **dispatch:** add the codex-local tool ([#354](https://github.com/jpe-nix/nix-agent-sandbox/issues/354)) ([fe7f94d](https://github.com/jpe-nix/nix-agent-sandbox/commit/fe7f94dec755a8765395b64b4897062d29310164))

## [1.49.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.48.0...v1.49.0) (2027-01-02)


### Features

* **image:** build a base image and one image per coding tool ([#352](https://github.com/jpe-nix/nix-agent-sandbox/issues/352)) ([5679289](https://github.com/jpe-nix/nix-agent-sandbox/commit/5679289410e41a7995826a6158c9bffd394a49d8))

## [1.48.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.47.0...v1.48.0) (2027-01-01)


### Features

* **dispatch:** read the start and job limits from the hardening defaults ([#350](https://github.com/jpe-nix/nix-agent-sandbox/issues/350)) ([1206348](https://github.com/jpe-nix/nix-agent-sandbox/commit/1206348629f84bf97bd6df46af6a9429dfc47512))

## [1.47.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.46.0...v1.47.0) (2026-12-30)


### Features

* **dispatch:** make research a start-job flag ([#342](https://github.com/jpe-nix/nix-agent-sandbox/issues/342)) ([2fe46ae](https://github.com/jpe-nix/nix-agent-sandbox/commit/2fe46aed37a48b4b57523bae6dc76b4a86041fe8))
* **dispatch:** start research jobs with the read role ([#343](https://github.com/jpe-nix/nix-agent-sandbox/issues/343)) ([88b337b](https://github.com/jpe-nix/nix-agent-sandbox/commit/88b337b138f606fa3862eb502b7bac4a09ee6809))


### Bug Fixes

* **entrypoint:** block unsafe ZCode research tools ([#344](https://github.com/jpe-nix/nix-agent-sandbox/issues/344)) ([199d1e0](https://github.com/jpe-nix/nix-agent-sandbox/commit/199d1e0a625e6b5f68b372a502432660a7448aeb))
* **entrypoint:** stream agent progress to the job log ([#339](https://github.com/jpe-nix/nix-agent-sandbox/issues/339)) ([f7cf73f](https://github.com/jpe-nix/nix-agent-sandbox/commit/f7cf73f4c0d1e079e59af3a2a9ad879a47d5fee8))

## [1.46.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.45.0...v1.46.0) (2026-12-25)


### Features

* **agent:** qwen-code-qwencloud run j-b98750253bde8568 ([6202f72](https://github.com/jpe-nix/nix-agent-sandbox/commit/6202f72e8a62421f752d0d740a644aa8da7d703c))


### Bug Fixes

* **image:** take the Cursor program from nixpkgs ([#337](https://github.com/jpe-nix/nix-agent-sandbox/issues/337)) ([6202f72](https://github.com/jpe-nix/nix-agent-sandbox/commit/6202f72e8a62421f752d0d740a644aa8da7d703c))

## [1.45.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.44.0...v1.45.0) (2026-12-24)


### Features

* **image:** give every coding tool the shared "native first" rule ([#334](https://github.com/jpe-nix/nix-agent-sandbox/issues/334)) ([ad85585](https://github.com/jpe-nix/nix-agent-sandbox/commit/ad855854c41598b00cf17cb3815981e451935c53))

## [1.44.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.43.0...v1.44.0) (2026-12-24)


### Features

* **ci-resolver:** log one line for every finished pass ([#333](https://github.com/jpe-nix/nix-agent-sandbox/issues/333)) ([62ae028](https://github.com/jpe-nix/nix-agent-sandbox/commit/62ae028b011fe924d9b4731ecaebe10eecd464bd))
* **image:** carry the host scripts at a fixed path ([#331](https://github.com/jpe-nix/nix-agent-sandbox/issues/331)) ([b77e171](https://github.com/jpe-nix/nix-agent-sandbox/commit/b77e17158d4100e2992f64108feda19fad6c74cf))

## [1.43.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.42.1...v1.43.0) (2026-12-24)


### Features

* **ci-resolver:** log status, call and message of a refused GitHub request ([#329](https://github.com/jpe-nix/nix-agent-sandbox/issues/329)) ([a4c621f](https://github.com/jpe-nix/nix-agent-sandbox/commit/a4c621fd20e34bfdc6dcba050d0013d4f0554810))

## [1.42.1](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.42.0...v1.42.1) (2026-12-24)


### Bug Fixes

* **dispatch:** read the cloned repository for progress and patches ([#327](https://github.com/jpe-nix/nix-agent-sandbox/issues/327)) ([d75bfed](https://github.com/jpe-nix/nix-agent-sandbox/commit/d75bfedfd0ecaada2700f3ec0d7797086906dd85))

## [1.42.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.41.0...v1.42.0) (2026-12-23)


### Features

* **dispatch:** set the shared telemetry labels on every job ([#325](https://github.com/jpe-nix/nix-agent-sandbox/issues/325)) ([3a07cad](https://github.com/jpe-nix/nix-agent-sandbox/commit/3a07cad5bbbcdea3f14abd9a4068dcd318d3071c))

## [1.41.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.40.1...v1.41.0) (2026-12-23)


### Features

* **agent:** qwen-code-local run j-646ea1aab66e07d6 ([918b204](https://github.com/jpe-nix/nix-agent-sandbox/commit/918b2044a0d6c0cf712250c2ac189e4fd3957ee9))


### Bug Fixes

* **dispatch:** name both exit 76 causes in the zcode retry texts ([#323](https://github.com/jpe-nix/nix-agent-sandbox/issues/323)) ([918b204](https://github.com/jpe-nix/nix-agent-sandbox/commit/918b2044a0d6c0cf712250c2ac189e4fd3957ee9))

## [1.40.1](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.40.0...v1.40.1) (2026-12-23)


### Bug Fixes

* **image:** bring markdownlint-cli2, awk and sed to every job ([#321](https://github.com/jpe-nix/nix-agent-sandbox/issues/321)) ([bf3cb04](https://github.com/jpe-nix/nix-agent-sandbox/commit/bf3cb047e8a3da310fe4b0de4c7228a50cfa2c23))

## [1.40.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.39.1...v1.40.0) (2026-12-23)


### Features

* **agent:** qwen-code-local run j-d77f23d541cc942a ([19e1f23](https://github.com/jpe-nix/nix-agent-sandbox/commit/19e1f234da0220d50bd5c9f56509fc078e071926))


### Bug Fixes

* **dispatch:** leave a created container to its live manager on refresh ([#318](https://github.com/jpe-nix/nix-agent-sandbox/issues/318)) ([19e1f23](https://github.com/jpe-nix/nix-agent-sandbox/commit/19e1f234da0220d50bd5c9f56509fc078e071926))
* **image:** give every job tool the same standing instructions ([#320](https://github.com/jpe-nix/nix-agent-sandbox/issues/320)) ([9b4512c](https://github.com/jpe-nix/nix-agent-sandbox/commit/9b4512c3e99ba380029b350106914504ddfffe59))

## [1.39.1](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.39.0...v1.39.1) (2026-12-23)


### Bug Fixes

* **dispatch:** return the whole stored log as the answer of a job ([#316](https://github.com/jpe-nix/nix-agent-sandbox/issues/316)) ([a772cdf](https://github.com/jpe-nix/nix-agent-sandbox/commit/a772cdf341f741628ec3f7961551bc7e99ca1b0a))

## [1.39.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.38.0...v1.39.0) (2026-12-22)


### Features

* **image:** turn npm install scripts off ([#315](https://github.com/jpe-nix/nix-agent-sandbox/issues/315)) ([1c23913](https://github.com/jpe-nix/nix-agent-sandbox/commit/1c239137aee4c8c29f2ad8aa70d84ca1d9e24366))


### Bug Fixes

* **dispatch:** retry a zcode job without provider balance on the fallback tool ([#313](https://github.com/jpe-nix/nix-agent-sandbox/issues/313)) ([b5f973f](https://github.com/jpe-nix/nix-agent-sandbox/commit/b5f973f84267f579da768a452e8fdb6121e30daa))

## [1.38.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.37.1...v1.38.0) (2026-12-22)


### Features

* **image:** put node, npm and npx on the agent's path ([#311](https://github.com/jpe-nix/nix-agent-sandbox/issues/311)) ([4d2612f](https://github.com/jpe-nix/nix-agent-sandbox/commit/4d2612f52926c52b3471da1e12242bae02040299))


### Bug Fixes

* **agent-image:** keep synced branches free of force-pushes ([#310](https://github.com/jpe-nix/nix-agent-sandbox/issues/310)) ([96a5ffe](https://github.com/jpe-nix/nix-agent-sandbox/commit/96a5ffe864a30c43017cc22d9e113c5e6bed6adf))

## [1.37.1](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.37.0...v1.37.1) (2026-12-21)


### Bug Fixes

* **entrypoint:** start the fallback tool run branch in the reused clone ([#308](https://github.com/jpe-nix/nix-agent-sandbox/issues/308)) ([0c08e4d](https://github.com/jpe-nix/nix-agent-sandbox/commit/0c08e4d18731a5f4b60854f2dc785101382cf9b7))

## [1.37.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.36.0...v1.37.0) (2026-12-20)


### Features

* **zcode:** read the Z.ai key from ext-ai and keep ZCode's native model ([#306](https://github.com/jpe-nix/nix-agent-sandbox/issues/306)) ([c0773fb](https://github.com/jpe-nix/nix-agent-sandbox/commit/c0773fb84526f67dd5fe0b87b38f99dbff1e1095))

## [1.36.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.35.0...v1.36.0) (2026-12-20)


### Features

* **untrusted-job:** restore the zcode and zcode-web tools ([#304](https://github.com/jpe-nix/nix-agent-sandbox/issues/304)) ([8c18168](https://github.com/jpe-nix/nix-agent-sandbox/commit/8c181689f60ab890765f524ea77a37798b7384ef))

## [1.35.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.34.0...v1.35.0) (2026-12-20)


### Features

* **dispatch:** supervise jobs by progress check-ins instead of a wall clock ([#301](https://github.com/jpe-nix/nix-agent-sandbox/issues/301)) ([995b0e0](https://github.com/jpe-nix/nix-agent-sandbox/commit/995b0e0dfc7f655a12853afe2974ddfa597fb845))


### Bug Fixes

* **sandbox:** give Cursor jobs OpenBao Agent configs for the Cursor roles ([#303](https://github.com/jpe-nix/nix-agent-sandbox/issues/303)) ([43c7da1](https://github.com/jpe-nix/nix-agent-sandbox/commit/43c7da17f7f3ff8b7cc8e53bda436069d14aaefa))

## [1.34.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.33.0...v1.34.0) (2026-12-19)


### Features

* **dispatch:** write a launch event for every sandbox job attempt ([#299](https://github.com/jpe-nix/nix-agent-sandbox/issues/299)) ([16b5b94](https://github.com/jpe-nix/nix-agent-sandbox/commit/16b5b942c5311d8165878e94891ddd7e909023df))

## [1.33.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.32.0...v1.33.0) (2026-12-19)


### Features

* **dispatch:** pass a host package index to sandbox jobs ([#296](https://github.com/jpe-nix/nix-agent-sandbox/issues/296)) ([3304933](https://github.com/jpe-nix/nix-agent-sandbox/commit/3304933bfd1d29b6ac7e146934ca4c04c7312330))
* qwen cloud and trusted local sandbox lanes ([#298](https://github.com/jpe-nix/nix-agent-sandbox/issues/298)) ([0ccbff3](https://github.com/jpe-nix/nix-agent-sandbox/commit/0ccbff304509d1a788d4dd13b0e2bfb471aa39e3))

## [1.32.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.31.1...v1.32.0) (2026-12-14)


### Features

* **untrusted-job:** rename the job runner, keep zcode-job as an alias ([#293](https://github.com/jpe-nix/nix-agent-sandbox/issues/293)) ([4e4a964](https://github.com/jpe-nix/nix-agent-sandbox/commit/4e4a9647531d18a98bd39aa431f7e1a8b3553127))

## [1.31.1](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.31.0...v1.31.1) (2026-12-14)


### Bug Fixes

* **agent-dispatch:** retry a rate-limited zcode job with the fallback tool inside the same job ([ecb8fd7](https://github.com/jpe-nix/nix-agent-sandbox/commit/ecb8fd78ea140a2f6e31d66edcf5a0058795ab58))

## [1.31.0](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.30.4...v1.31.0) (2026-12-14)


### Features

* **dispatch:** return workflow changes as a patch-ready diff ([#289](https://github.com/jpe-nix/nix-agent-sandbox/issues/289)) ([b711b01](https://github.com/jpe-nix/nix-agent-sandbox/commit/b711b0158b5fa393cdce32c89871c97ebf5a9082))


### Bug Fixes

* **zcode-job:** fall back to qwen-code when zcode is rate-limited ([#290](https://github.com/jpe-nix/nix-agent-sandbox/issues/290)) ([8260349](https://github.com/jpe-nix/nix-agent-sandbox/commit/8260349218d72f97339210fecffd37bd6c56cfc1))
* **zcode:** give ZCode 4 a credential secret in headless containers ([#287](https://github.com/jpe-nix/nix-agent-sandbox/issues/287)) ([543792d](https://github.com/jpe-nix/nix-agent-sandbox/commit/543792dcf6e0a6b4303466a5c1258daf38aab456))

## [1.30.4](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.30.3...v1.30.4) (2026-12-12)


### Bug Fixes

* **ci:** hold Determinate Nix at 3.24.5 so the Nix store cache restores ([#284](https://github.com/jpe-nix/nix-agent-sandbox/issues/284)) ([aa1d2e8](https://github.com/jpe-nix/nix-agent-sandbox/commit/aa1d2e8d546d2514c8ee77bf81c6efb2b98e0ffc))

## [1.30.3](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.30.2...v1.30.3) (2026-12-12)


### Bug Fixes

* **image:** publish the agent image under ghcr.io/jpe-nix ([#281](https://github.com/jpe-nix/nix-agent-sandbox/issues/281)) ([4a15610](https://github.com/jpe-nix/nix-agent-sandbox/commit/4a15610b505c2495be8cad202ad835300028d4ce))

## [1.30.2](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.30.1...v1.30.2) (2026-12-12)


### Bug Fixes

* **agent-image:** ship findutils so jobs can run find ([#277](https://github.com/jpe-nix/nix-agent-sandbox/issues/277)) ([b06f5ce](https://github.com/jpe-nix/nix-agent-sandbox/commit/b06f5ce5cd6839f3ebcd03637078a420b5d0b701))

## [1.30.1](https://github.com/jpe-nix/nix-agent-sandbox/compare/v1.30.0...v1.30.1) (2026-12-11)


### Bug Fixes

* **zcode:** select Flash for batch jobs ([#275](https://github.com/jpe-nix/nix-agent-sandbox/issues/275)) ([915316a](https://github.com/jpe-nix/nix-agent-sandbox/commit/915316ad435497a1fb1050695975821a0667e87d))

## [1.30.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.29.1...v1.30.0) (2026-11-24)


### Features

* **agent:** zcode run j-001126c0aaa88939 ([421d628](https://github.com/dryvist/nix-agent-sandbox/commit/421d6284fcf63db1cc1f6819b7f6b231408ace23))


### Bug Fixes

* **entrypoint:** report an existing agent PR instead of publishing a duplicate ([#271](https://github.com/dryvist/nix-agent-sandbox/issues/271)) ([421d628](https://github.com/dryvist/nix-agent-sandbox/commit/421d6284fcf63db1cc1f6819b7f6b231408ace23))

## [1.29.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.29.0...v1.29.1) (2026-11-23)


### Bug Fixes

* **entrypoint:** send mode and type on a published deletion ([#268](https://github.com/dryvist/nix-agent-sandbox/issues/268)) ([89a16b0](https://github.com/dryvist/nix-agent-sandbox/commit/89a16b044ea6dca75fcfbb019f090daf3d79e9c1))

## [1.29.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.28.2...v1.29.0) (2026-11-23)


### Features

* **agent:** opencode-qwen run j-566f305e7e22e43b ([c958d17](https://github.com/dryvist/nix-agent-sandbox/commit/c958d1727c18b9ff3992a75165390479da43d2b0))


### Bug Fixes

* **entrypoint:** publish only the agent's own paths ([#265](https://github.com/dryvist/nix-agent-sandbox/issues/265)) ([c958d17](https://github.com/dryvist/nix-agent-sandbox/commit/c958d1727c18b9ff3992a75165390479da43d2b0))

## [1.28.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.28.1...v1.28.2) (2026-11-23)


### Bug Fixes

* **bao-agent:** render the tracker token only when its field exists ([#263](https://github.com/dryvist/nix-agent-sandbox/issues/263)) ([e7e72b7](https://github.com/dryvist/nix-agent-sandbox/commit/e7e72b776e95aac8c3694aac5f91f38767fdb9de))

## [1.28.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.28.0...v1.28.1) (2026-11-22)


### Bug Fixes

* **ci:** run the full flake suite in its own job on main ([#261](https://github.com/dryvist/nix-agent-sandbox/issues/261)) ([e6d132b](https://github.com/dryvist/nix-agent-sandbox/commit/e6d132b188d38c2c3f9c853448a5eab35a6df854))

## [1.28.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.27.0...v1.28.0) (2026-11-22)


### Features

* **entrypoint:** open the agent PR with the newest commit's title and body ([#259](https://github.com/dryvist/nix-agent-sandbox/issues/259)) ([1b5a2da](https://github.com/dryvist/nix-agent-sandbox/commit/1b5a2da7fa782c452e8a93fc661aa7ed19963760))

## [1.27.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.26.0...v1.27.0) (2026-11-20)


### Features

* **dispatch:** read repository owners from AGENT_REPO_ALLOWLIST ([#253](https://github.com/dryvist/nix-agent-sandbox/issues/253)) ([0dc48f8](https://github.com/dryvist/nix-agent-sandbox/commit/0dc48f897d2977e740963692c5903978b518a58a))

## [1.26.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.25.0...v1.26.0) (2026-11-18)


### Features

* **agent:** autonomous opencode-qwen run j-52484a66b79ade47 ([#250](https://github.com/dryvist/nix-agent-sandbox/issues/250)) ([ed95165](https://github.com/dryvist/nix-agent-sandbox/commit/ed95165376e6196a9df5f95bdf5e5f251948d47c))

## [1.25.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.24.2...v1.25.0) (2026-11-18)


### Features

* **dispatch:** keep the work of failed and cancelled jobs ([fad34f6](https://github.com/dryvist/nix-agent-sandbox/commit/fad34f60a585a244a5734d394b7019eae0fa80e8))
* **dispatch:** keep the work of failed and cancelled jobs ([#248](https://github.com/dryvist/nix-agent-sandbox/issues/248)) ([eddc13e](https://github.com/dryvist/nix-agent-sandbox/commit/eddc13e63d98e5b0b7e1737f9d1d3cca7d5ca1ce))

## [1.24.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.24.1...v1.24.2) (2026-11-16)


### Bug Fixes

* **dispatch:** stop filing a tracker task per finished run ([#246](https://github.com/dryvist/nix-agent-sandbox/issues/246)) ([323df12](https://github.com/dryvist/nix-agent-sandbox/commit/323df120a12095dc21e7fffd0af14601c3cbd909))

## [1.24.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.24.0...v1.24.1) (2026-11-16)


### Bug Fixes

* **zcode-job:** call the system ssh on darwin ([#244](https://github.com/dryvist/nix-agent-sandbox/issues/244)) ([64fbef0](https://github.com/dryvist/nix-agent-sandbox/commit/64fbef03d85557b0d54e82aea8a789b42c72b5ef))

## [1.24.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.23.0...v1.24.0) (2026-11-15)


### Features

* **tools:** add a router-backed Claude Code batch tool ([#241](https://github.com/dryvist/nix-agent-sandbox/issues/241)) ([77f93b7](https://github.com/dryvist/nix-agent-sandbox/commit/77f93b7ba3c7257a7ae680c9293bbd04aa7ca380))

## [1.23.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.22.1...v1.23.0) (2026-11-15)


### Features

* **agent:** zcode run j-18dc61c934bfedf8 ([9b03dde](https://github.com/dryvist/nix-agent-sandbox/commit/9b03dde3b37dd00b0fddac9748f34d229e751999))


### Bug Fixes

* **agent:** run opencode-qwen under the OpenCode roles without tracker access ([#237](https://github.com/dryvist/nix-agent-sandbox/issues/237)) ([9b03dde](https://github.com/dryvist/nix-agent-sandbox/commit/9b03dde3b37dd00b0fddac9748f34d229e751999))

## [1.22.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.22.0...v1.22.1) (2026-11-14)


### Bug Fixes

* **dispatch:** read the result tail boundary byte by offset ([#235](https://github.com/dryvist/nix-agent-sandbox/issues/235)) ([361ca34](https://github.com/dryvist/nix-agent-sandbox/commit/361ca34c1ad40e20b832aad4aca059e1395d50e1))

## [1.22.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.21.0...v1.22.0) (2026-11-14)


### Features

* **agent:** zcode run j-3994bfecc2281085 ([db4653e](https://github.com/dryvist/nix-agent-sandbox/commit/db4653e8d66e5b152720f2af086a20c38f73cfbc))


### Bug Fixes

* **zcode-job:** report the dispatcher refusal reason ([#233](https://github.com/dryvist/nix-agent-sandbox/issues/233)) ([db4653e](https://github.com/dryvist/nix-agent-sandbox/commit/db4653e8d66e5b152720f2af086a20c38f73cfbc))

## [1.21.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.20.0...v1.21.0) (2026-11-14)


### Features

* **agent:** zcode run j-fe603027fb23d65f ([0f15e33](https://github.com/dryvist/nix-agent-sandbox/commit/0f15e3348fa0d9d4cc7025622874614c8e893eaa))


### Bug Fixes

* **agent:** start qwen-code with a profile that has no tracker or incident tokens ([#231](https://github.com/dryvist/nix-agent-sandbox/issues/231)) ([0f15e33](https://github.com/dryvist/nix-agent-sandbox/commit/0f15e3348fa0d9d4cc7025622874614c8e893eaa))

## [1.20.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.19.5...v1.20.0) (2026-11-12)


### Features

* **agent:** add the opencode-qwen sandbox tool ([#225](https://github.com/dryvist/nix-agent-sandbox/issues/225)) ([f40a3a5](https://github.com/dryvist/nix-agent-sandbox/commit/f40a3a5099a37a52fb865f94cb34106185ec0080))

## [1.19.5](https://github.com/dryvist/nix-agent-sandbox/compare/v1.19.4...v1.19.5) (2026-11-11)


### Bug Fixes

* **agent-image:** use an explicit global excludes list ([#223](https://github.com/dryvist/nix-agent-sandbox/issues/223)) ([2afcb53](https://github.com/dryvist/nix-agent-sandbox/commit/2afcb53f83c94ec6b6a56d6fc92dfdcb12dfa0e3))

## [1.19.4](https://github.com/dryvist/nix-agent-sandbox/compare/v1.19.3...v1.19.4) (2026-11-11)


### Bug Fixes

* **agent-image:** anchor Nix result links in the global excludes ([a5e57e0](https://github.com/dryvist/nix-agent-sandbox/commit/a5e57e01700b5d95621a811e71973a6839281d98))
* **agent-image:** drop the editor template from the global excludes ([44f64be](https://github.com/dryvist/nix-agent-sandbox/commit/44f64beec16c29ad733627deb0990d1ff03cb1b9))
* **agent-image:** exclude caches and build output globally in git ([cf34617](https://github.com/dryvist/nix-agent-sandbox/commit/cf34617cfcd6007110336cbc80aef4394118abf9))
* **agent-image:** exclude caches and build output globally in git ([#221](https://github.com/dryvist/nix-agent-sandbox/issues/221)) ([6f5626c](https://github.com/dryvist/nix-agent-sandbox/commit/6f5626c759216a97689d779c71712846513d93f9))
* **agent-image:** keep .envrc stageable under the global excludes ([be20093](https://github.com/dryvist/nix-agent-sandbox/commit/be20093f6c69c4d3d810913f0cf6586fbcfafc6f))
* **agent-image:** limit global excludes to caches and editor files ([b55a473](https://github.com/dryvist/nix-agent-sandbox/commit/b55a47312593112049c11cd794d731abc70cf5c7))
* **agent-image:** point git at the image system gitconfig ([a90ed22](https://github.com/dryvist/nix-agent-sandbox/commit/a90ed22fdc4a36aec49facd4d1d93a19cc3dd85d))

## [1.19.3](https://github.com/dryvist/nix-agent-sandbox/compare/v1.19.2...v1.19.3) (2026-11-11)


### Bug Fixes

* **zcode-web:** take the model from ZAI_MODEL through one shared module ([#219](https://github.com/dryvist/nix-agent-sandbox/issues/219)) ([d3ec040](https://github.com/dryvist/nix-agent-sandbox/commit/d3ec0400121ff8d0a6fa807306fb209be2ea815e))

## [1.19.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.19.1...v1.19.2) (2026-11-11)


### Bug Fixes

* **dispatch:** accept the JacobPEvans-ai owner in the repository guard ([#216](https://github.com/dryvist/nix-agent-sandbox/issues/216)) ([04b5b9b](https://github.com/dryvist/nix-agent-sandbox/commit/04b5b9b1733de37d6451d7a8c203c3fca2d57d39))

## [1.19.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.19.0...v1.19.1) (2026-11-11)


### Bug Fixes

* **entrypoint:** keep the prompt out of the run commit and pull request ([#215](https://github.com/dryvist/nix-agent-sandbox/issues/215)) ([642d6f3](https://github.com/dryvist/nix-agent-sandbox/commit/642d6f37272892ef3d907dd52bb0d39c7e3703bb))

## [1.19.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.18.0...v1.19.0) (2026-11-09)


### Features

* **agent:** autonomous zcode run j-2663d29f1e14b511 ([#213](https://github.com/dryvist/nix-agent-sandbox/issues/213)) ([5bc9b87](https://github.com/dryvist/nix-agent-sandbox/commit/5bc9b879d0b91f3edde697800abd9119d7dce7ca))
* **agent:** zcode run j-2663d29f1e14b511 ([5bc9b87](https://github.com/dryvist/nix-agent-sandbox/commit/5bc9b879d0b91f3edde697800abd9119d7dce7ca))

## [1.18.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.17.0...v1.18.0) (2026-11-09)


### Features

* **agent:** zcode run j-2181574bf61fe8d4 ([130e5e6](https://github.com/dryvist/nix-agent-sandbox/commit/130e5e67fee62f7ec727d622a8db8461e2adc495))
* **opencode-local:** declare the model's context and output limits from the job environment ([#210](https://github.com/dryvist/nix-agent-sandbox/issues/210)) ([130e5e6](https://github.com/dryvist/nix-agent-sandbox/commit/130e5e67fee62f7ec727d622a8db8461e2adc495))

## [1.17.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.16.0...v1.17.0) (2026-11-09)


### Features

* **entrypoint:** fetch pull request heads as origin/pr refs ([#208](https://github.com/dryvist/nix-agent-sandbox/issues/208)) ([5bbc749](https://github.com/dryvist/nix-agent-sandbox/commit/5bbc7498b1185e9374a992140152b102d24b5711))

## [1.16.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.15.0...v1.16.0) (2026-11-09)


### Features

* **cursor-agent:** run batch jobs with the Cursor API key ([#206](https://github.com/dryvist/nix-agent-sandbox/issues/206)) ([963d6be](https://github.com/dryvist/nix-agent-sandbox/commit/963d6be926d8d32d0d4cf4eba1d1fea7e7057d22))

## [1.15.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.14.0...v1.15.0) (2026-11-09)


### Features

* **opencode-local:** use the local-only router key ([#203](https://github.com/dryvist/nix-agent-sandbox/issues/203)) ([403ec87](https://github.com/dryvist/nix-agent-sandbox/commit/403ec8724102d0f23b3a607b5268206174ad3bf5))

## [1.14.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.13.4...v1.14.0) (2026-11-09)


### Features

* **sandbox:** ship the repo-check toolchain in the job image ([#201](https://github.com/dryvist/nix-agent-sandbox/issues/201)) ([4f36590](https://github.com/dryvist/nix-agent-sandbox/commit/4f3659008b0a39845e4d8303c2fafb28d60740d3))

## [1.13.4](https://github.com/dryvist/nix-agent-sandbox/compare/v1.13.3...v1.13.4) (2026-11-09)


### Bug Fixes

* **entrypoint:** open ready PRs and report success when the branch PR exists ([#198](https://github.com/dryvist/nix-agent-sandbox/issues/198)) ([af8d09d](https://github.com/dryvist/nix-agent-sandbox/commit/af8d09d41bd11b97529efdd8c4dfd360c2b2cdef))

## [1.13.3](https://github.com/dryvist/nix-agent-sandbox/compare/v1.13.2...v1.13.3) (2026-11-06)


### Bug Fixes

* **ci-resolver:** try local model tier before cloud ([#193](https://github.com/dryvist/nix-agent-sandbox/issues/193)) ([f700aca](https://github.com/dryvist/nix-agent-sandbox/commit/f700aca4919724dd70b51000df8e1321cedcf5cc))

## [1.13.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.13.1...v1.13.2) (2026-11-05)


### Bug Fixes

* **agent-cli:** retire local --repo mode and stop forwarding GitHub tokens ([#189](https://github.com/dryvist/nix-agent-sandbox/issues/189)) ([6fab8ba](https://github.com/dryvist/nix-agent-sandbox/commit/6fab8ba03a304e92c99ac2be27410801d4fce10e))

## [1.13.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.13.0...v1.13.1) (2026-11-05)


### Bug Fixes

* **zcode-job:** check repo visibility with an anonymous git read ([#190](https://github.com/dryvist/nix-agent-sandbox/issues/190)) ([69776ec](https://github.com/dryvist/nix-agent-sandbox/commit/69776ec1536e765ff2552be1bc97eb9053d19c59))

## [1.13.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.12.0...v1.13.0) (2026-11-04)


### Features

* **agent:** autonomous zcode run j-71f32b1ed94b42c6 ([#185](https://github.com/dryvist/nix-agent-sandbox/issues/185)) ([9fd896a](https://github.com/dryvist/nix-agent-sandbox/commit/9fd896a131b6bdf8df5f0161888ba8fc5ecc702a))

## [1.12.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.11.4...v1.12.0) (2026-11-04)


### Features

* **zcode-job:** require the public marker and verify repository visibility before dispatch ([#179](https://github.com/dryvist/nix-agent-sandbox/issues/179)) ([b991fd6](https://github.com/dryvist/nix-agent-sandbox/commit/b991fd635512703ab0b72f1e896d727f4ac2c219))


### Bug Fixes

* **zcode-job:** accept a visibility answer only when it is one object ([29f31d0](https://github.com/dryvist/nix-agent-sandbox/commit/29f31d0bd9b272bd9745666914dc3381f1e09bbc))
* **zcode-job:** bind the visibility check to the requested repository ([007bcf6](https://github.com/dryvist/nix-agent-sandbox/commit/007bcf6f4d2e09b3f75de5d53a7af27c6ff7dd2e))
* **zcode-job:** initialise the submitted flag before use ([733b660](https://github.com/dryvist/nix-agent-sandbox/commit/733b660443ab883cda7ab9054616752046d0c195))
* **zcode-job:** verify the job repository is public before continue ([d0cb59c](https://github.com/dryvist/nix-agent-sandbox/commit/d0cb59c21e60d92d865673939c5481a2b5857c45))

## [1.11.4](https://github.com/dryvist/nix-agent-sandbox/compare/v1.11.3...v1.11.4) (2026-11-03)


### Bug Fixes

* open agent PRs as drafts with no label ([#182](https://github.com/dryvist/nix-agent-sandbox/issues/182)) ([bc0c893](https://github.com/dryvist/nix-agent-sandbox/commit/bc0c893472a1284f98a8aa3ab5155f71b9df958c))

## [1.11.3](https://github.com/dryvist/nix-agent-sandbox/compare/v1.11.2...v1.11.3) (2026-11-02)


### Bug Fixes

* **dispatch:** make per-job ntfy posts opt-in (AGENT_DISPATCH_NTFY_JOBS) ([#177](https://github.com/dryvist/nix-agent-sandbox/issues/177)) ([99b20d1](https://github.com/dryvist/nix-agent-sandbox/commit/99b20d1e703a5752189937382569d2f4a584d10f))

## [1.11.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.11.1...v1.11.2) (2026-11-02)


### Bug Fixes

* **bao-agent:** keep the job alive after the agent token expires ([#175](https://github.com/dryvist/nix-agent-sandbox/issues/175)) ([4e802de](https://github.com/dryvist/nix-agent-sandbox/commit/4e802de87e729e5dc06f2da32f58469a83ea355e))

## [1.11.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.11.0...v1.11.1) (2026-11-02)


### Bug Fixes

* **entrypoint:** document that opencode requires AGENT_RUN_ID ([#173](https://github.com/dryvist/nix-agent-sandbox/issues/173)) ([2b9b96d](https://github.com/dryvist/nix-agent-sandbox/commit/2b9b96d838f0ea41596431e04733f152b0940518))

## [1.11.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.6...v1.11.0) (2026-11-02)


### Features

* **entrypoint:** select the OpenCode model from router order ([#171](https://github.com/dryvist/nix-agent-sandbox/issues/171)) ([3c981ac](https://github.com/dryvist/nix-agent-sandbox/commit/3c981ac074ebe399f5cf8870b654f65abc91ee74))

## [1.10.6](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.5...v1.10.6) (2026-11-02)


### Bug Fixes

* **opencode:** default the sandbox model to go-mimo-flash ([#169](https://github.com/dryvist/nix-agent-sandbox/issues/169)) ([fa01ba5](https://github.com/dryvist/nix-agent-sandbox/commit/fa01ba51f1af748ee33d815353b77fc162fc59f2))

## [1.10.5](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.4...v1.10.5) (2026-11-02)


### Bug Fixes

* **entrypoint:** take the Z.ai model only from OpenBao ZAI_MODEL ([#167](https://github.com/dryvist/nix-agent-sandbox/issues/167)) ([43baf59](https://github.com/dryvist/nix-agent-sandbox/commit/43baf59b613fe7be43aa4c84f300b9bf4f4dc72c))

## [1.10.4](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.3...v1.10.4) (2026-11-02)


### Bug Fixes

* **entrypoint:** pass a lowercase opencode log level ([#165](https://github.com/dryvist/nix-agent-sandbox/issues/165)) ([568ac5f](https://github.com/dryvist/nix-agent-sandbox/commit/568ac5f0be2efedf01ab5d7f1e9357fcfdd3a5f3))

## [1.10.3](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.2...v1.10.3) (2026-11-02)


### Bug Fixes

* **dispatch:** keep the container stderr stream in the run log ([#163](https://github.com/dryvist/nix-agent-sandbox/issues/163)) ([92322e5](https://github.com/dryvist/nix-agent-sandbox/commit/92322e591dc9c6a73cce5b1ff424a3b35f2081d3))

## [1.10.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.1...v1.10.2) (2026-11-02)


### Bug Fixes

* **tests:** expect opencode log flags in argv and read ENTRYPOINT ([3e86b57](https://github.com/dryvist/nix-agent-sandbox/commit/3e86b57e1ef4a48b07cdce693736ac7d5279c717))
* **tests:** expect opencode log flags in argv assertions ([#161](https://github.com/dryvist/nix-agent-sandbox/issues/161)) ([3e86b57](https://github.com/dryvist/nix-agent-sandbox/commit/3e86b57e1ef4a48b07cdce693736ac7d5279c717))

## [1.10.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.10.0...v1.10.1) (2026-11-02)


### Bug Fixes

* **entrypoint:** print opencode logs into the run log ([#159](https://github.com/dryvist/nix-agent-sandbox/issues/159)) ([81c686a](https://github.com/dryvist/nix-agent-sandbox/commit/81c686ae6222847d4ed2f6e2f07a604cafc90122))

## [1.10.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.9.1...v1.10.0) (2026-11-02)


### Features

* **dispatch:** return a redacted output tail and add zcode-job result --output ([#157](https://github.com/dryvist/nix-agent-sandbox/issues/157)) ([d25246f](https://github.com/dryvist/nix-agent-sandbox/commit/d25246f2d7548cc8f0f0cc0d3dc57e0f324d1794))

## [1.9.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.9.0...v1.9.1) (2026-11-02)


### Bug Fixes

* **opencode:** use the opencode-public-cheap and medium router groups; default ZCode to GLM-5.3 ([#155](https://github.com/dryvist/nix-agent-sandbox/issues/155)) ([05f6577](https://github.com/dryvist/nix-agent-sandbox/commit/05f6577873b98512b9279f02c273293cd93e40ee))

## [1.9.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.8.0...v1.9.0) (2026-11-01)


### Features

* run zcode and opencode jobs under per-tool OpenBao roles ([#153](https://github.com/dryvist/nix-agent-sandbox/issues/153)) ([31edec2](https://github.com/dryvist/nix-agent-sandbox/commit/31edec2113ecc0323cc1962f9b1f1723968d7756))

## [1.8.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.7.1...v1.8.0) (2026-11-01)


### Features

* **zcode-job:** wait for a one-line DONE or FAIL result ([#151](https://github.com/dryvist/nix-agent-sandbox/issues/151)) ([ffa4f99](https://github.com/dryvist/nix-agent-sandbox/commit/ffa4f99e8d9eea383a07a37363bcfd0c18cfd343))

## [1.7.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.7.0...v1.7.1) (2026-11-01)


### Bug Fixes

* **dispatch:** bypass the egress proxy for loopback and route OpenCode to public-cheap ([#149](https://github.com/dryvist/nix-agent-sandbox/issues/149)) ([ab4f346](https://github.com/dryvist/nix-agent-sandbox/commit/ab4f34647a04e998ad889bc1ac4f46137327e721))

## [1.7.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.6.0...v1.7.0) (2026-10-26)


### Features

* **dispatch:** refuse the write mint unless ai-untrusted-ok is true ([#147](https://github.com/dryvist/nix-agent-sandbox/issues/147)) ([6141ba4](https://github.com/dryvist/nix-agent-sandbox/commit/6141ba43ca8d91f193d40e58d7eb9b398fe6ad35))

## [1.6.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.5.5...v1.6.0) (2026-10-24)


### Features

* **sandbox:** ship git-town and ghq and branch from a fresh origin/HEAD ([#145](https://github.com/dryvist/nix-agent-sandbox/issues/145)) ([a880e8b](https://github.com/dryvist/nix-agent-sandbox/commit/a880e8bb0cc50755e90bcb64e16db73b44fdce25))

## [1.5.5](https://github.com/dryvist/nix-agent-sandbox/compare/v1.5.4...v1.5.5) (2026-10-24)


### Bug Fixes

* **entrypoint:** close Codex stdin and fail on an empty final message ([#143](https://github.com/dryvist/nix-agent-sandbox/issues/143)) ([439de00](https://github.com/dryvist/nix-agent-sandbox/commit/439de0032014300c0d9e04f5f842372ee7deb3b1))

## [1.5.4](https://github.com/dryvist/nix-agent-sandbox/compare/v1.5.3...v1.5.4) (2026-10-19)


### Bug Fixes

* **bao-agent:** read the router key from its own leaf ([#136](https://github.com/dryvist/nix-agent-sandbox/issues/136)) ([2447682](https://github.com/dryvist/nix-agent-sandbox/commit/2447682825bdaad805fcc8fe0ac5d94b7482dfb7))

## [1.5.3](https://github.com/dryvist/nix-agent-sandbox/compare/v1.5.2...v1.5.3) (2026-10-18)


### Bug Fixes

* **entrypoint:** export the prompt file contents to the OpenBao Agent child ([#134](https://github.com/dryvist/nix-agent-sandbox/issues/134)) ([4e29fbc](https://github.com/dryvist/nix-agent-sandbox/commit/4e29fbc20f7764ab626ab4c94dc32e2b1d719809))

## [1.5.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.5.1...v1.5.2) (2026-10-18)


### Bug Fixes

* **ci:** map the zcode job module to its flake check ([afcaf3e](https://github.com/dryvist/nix-agent-sandbox/commit/afcaf3e4770a6d3063daac8822a12b7aa0e27f6a))
* **zcode-job:** accept owner wildcards in the allowedRepos option type ([598a26b](https://github.com/dryvist/nix-agent-sandbox/commit/598a26bdfefc668d0be788d1406a741f7b4cd312))
* **zcode-job:** accept owner wildcards in the allowedRepos option type ([#132](https://github.com/dryvist/nix-agent-sandbox/issues/132)) ([38820ed](https://github.com/dryvist/nix-agent-sandbox/commit/38820ed7bc9435d8fe6ec41859a1bb8727982c09))

## [1.5.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.5.0...v1.5.1) (2026-10-18)


### Bug Fixes

* **dispatch:** validate created PR identity case-insensitively ([34f3c18](https://github.com/dryvist/nix-agent-sandbox/commit/34f3c18bb4c2f3d4e629071d1da80c7d3398a4c4))
* **entrypoint:** fail when PR lookup returns no URL ([9bd0ed0](https://github.com/dryvist/nix-agent-sandbox/commit/9bd0ed0203f274ab5a747c9819e60cb20bd6b9a6))
* **pr:** require human review label for agent PRs ([#124](https://github.com/dryvist/nix-agent-sandbox/issues/124)) ([b746028](https://github.com/dryvist/nix-agent-sandbox/commit/b74602821938ffc0fbe8315f49a7df7ba43ff6a2))

## [1.5.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.4.0...v1.5.0) (2026-10-18)


### Features

* **zcode:** run the batch profile without tracker access ([#127](https://github.com/dryvist/nix-agent-sandbox/issues/127)) ([f117930](https://github.com/dryvist/nix-agent-sandbox/commit/f1179302023b8a0bcfe7cd37c4fa20b7e084de08))

## [1.4.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.3.1...v1.4.0) (2026-10-15)


### Features

* **image:** package Zammad MCP dependencies ([e026324](https://github.com/dryvist/nix-agent-sandbox/commit/e0263245b88cca444316ffd56496caf647c5aeaf))

## [1.3.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.3.0...v1.3.1) (2026-10-15)


### Bug Fixes

* **entrypoint:** quote the repo-less README without shellcheck findings ([28d871a](https://github.com/dryvist/nix-agent-sandbox/commit/28d871ab724f0d283eec601deaf9fd17c2e66e35))

## [1.3.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.2.3...v1.3.0) (2026-10-15)


### Features

* **dispatch:** allow repo-less zcode mirror sessions ([e3ac62b](https://github.com/dryvist/nix-agent-sandbox/commit/e3ac62b7eedcee859c9d6bb51b37bd58349b76b6))

## [1.2.3](https://github.com/dryvist/nix-agent-sandbox/compare/v1.2.2...v1.2.3) (2026-10-15)


### Bug Fixes

* **dispatch:** mint wrapped SecretIDs with the bao CLI ([108acfc](https://github.com/dryvist/nix-agent-sandbox/commit/108acfc29eb233bf3efd22268fb3f4e84c63a965))

## [1.2.2](https://github.com/dryvist/nix-agent-sandbox/compare/v1.2.1...v1.2.2) (2026-10-14)


### Bug Fixes

* **dispatch:** mint the agents token by repository owner name ([#105](https://github.com/dryvist/nix-agent-sandbox/issues/105)) ([4d21c4a](https://github.com/dryvist/nix-agent-sandbox/commit/4d21c4ac249abe08c6eabd21475a744ee72c922b))

## [1.2.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.2.0...v1.2.1) (2026-10-14)


### Bug Fixes

* **entrypoint:** define the agent-router provider for the OpenCode batch run ([#103](https://github.com/dryvist/nix-agent-sandbox/issues/103)) ([37e261e](https://github.com/dryvist/nix-agent-sandbox/commit/37e261eb3c457494e2e976e93bf75cb67d897c12))

## [1.2.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.1.1...v1.2.0) (2026-10-13)


### Features

* **sandbox:** add job credentials, MCP configuration and repository scope checks ([#101](https://github.com/dryvist/nix-agent-sandbox/issues/101)) ([1ec8484](https://github.com/dryvist/nix-agent-sandbox/commit/1ec84845a890744d5c651a7a60f7da8540400423))

## [1.1.1](https://github.com/dryvist/nix-agent-sandbox/compare/v1.1.0...v1.1.1) (2026-10-12)


### Bug Fixes

* **dispatch:** route batch agents through the router ([#97](https://github.com/dryvist/nix-agent-sandbox/issues/97)) ([c652be8](https://github.com/dryvist/nix-agent-sandbox/commit/c652be84b98882ce3e5d3bdb7178419119a6e9db))

## [1.1.0](https://github.com/dryvist/nix-agent-sandbox/compare/v1.0.0...v1.1.0) (2026-10-11)


### Features

* **ci-resolver:** add the org CI failure reconciler ([#92](https://github.com/dryvist/nix-agent-sandbox/issues/92)) ([5df3235](https://github.com/dryvist/nix-agent-sandbox/commit/5df32353fb5e0f7e4f12d4275f034fd987a5d602))
* **dispatch:** add a fix mode that publishes a guarded patch from the host ([#91](https://github.com/dryvist/nix-agent-sandbox/issues/91)) ([f0062c3](https://github.com/dryvist/nix-agent-sandbox/commit/f0062c3e2eeee81f7b528ef7a2cba4dc33a875c4))
* **dispatch:** scan fix-mode additions with gitleaks on the host ([#96](https://github.com/dryvist/nix-agent-sandbox/issues/96)) ([7e2cecd](https://github.com/dryvist/nix-agent-sandbox/commit/7e2cecd35d9a42456f95e84cfd550de7def52d61))


### Bug Fixes

* **repo-groups:** update the private docs repository name ([#95](https://github.com/dryvist/nix-agent-sandbox/issues/95)) ([61380ac](https://github.com/dryvist/nix-agent-sandbox/commit/61380ac9450b9cd400c85e08c7291d29b08ef2c5))

## 1.0.0 (2026-10-11)


### ⚠ BREAKING CHANGES

* profiles use `env` (a list of variable names) in place of `kv`, and the container no longer fetches secrets itself.

### Features

* **agent-cli:** inject subscription-OAuth creds per run ([#9](https://github.com/dryvist/nix-agent-sandbox/issues/9)) ([4b480e9](https://github.com/dryvist/nix-agent-sandbox/commit/4b480e986772a4489feaf2269d77e4128987c436))
* **agent-cli:** persist run transcripts to a host spool for Splunk ([#18](https://github.com/dryvist/nix-agent-sandbox/issues/18)) ([43bacd2](https://github.com/dryvist/nix-agent-sandbox/commit/43bacd2d8978e1c5ca12fbb070785adfc1681d8b))
* **agent-cli:** spool daily CLI logs ([#50](https://github.com/dryvist/nix-agent-sandbox/issues/50)) ([49c7583](https://github.com/dryvist/nix-agent-sandbox/commit/49c7583b00d047902499fe5b4744ec29fc1cc23f))
* **agent-dispatch:** add the agent-dispatch job dispatcher ([8530231](https://github.com/dryvist/nix-agent-sandbox/commit/8530231fe7e9055d8b0a640cb16d3fa9dbe2f901))
* **agent-dispatch:** add the host job dispatcher and its SSH entrypoint ([b0bfc41](https://github.com/dryvist/nix-agent-sandbox/commit/b0bfc41042c87778306fb5ed1d9aac8f0def820c))
* **agent-dispatch:** renew the login token while a job runs ([3ae6a2f](https://github.com/dryvist/nix-agent-sandbox/commit/3ae6a2f3866eeac75b12aa58432137235b6eccb7))
* **agent-dispatch:** renew the login token while a job runs ([38f9adf](https://github.com/dryvist/nix-agent-sandbox/commit/38f9adf2df428a72e3124b6c7f175ce9bfd8bc2d))
* **agent-dispatch:** terminal sessions, public-only repositories, signed publish ([#71](https://github.com/dryvist/nix-agent-sandbox/issues/71)) ([b5587ff](https://github.com/dryvist/nix-agent-sandbox/commit/b5587ffb8256c396bbd3cef245f22011d258876e))
* **agent-sandbox:** add Qwen Code CLI support ([#60](https://github.com/dryvist/nix-agent-sandbox/issues/60)) ([aca08df](https://github.com/dryvist/nix-agent-sandbox/commit/aca08dfa94510820ef3c60abf3cfc4f01de06af5))
* **agent:** default sweep concurrency to eight ([d93e5d4](https://github.com/dryvist/nix-agent-sandbox/commit/d93e5d4bffd138e56c7990c18487fc9c856566a4))
* **agent:** default sweep concurrency to eight ([b2cc3ca](https://github.com/dryvist/nix-agent-sandbox/commit/b2cc3ca702dc792114dc36a255c16ba8dc6a3223))
* container resource ceilings, hardening flags, timeout, gitleaks pre-push ([#16](https://github.com/dryvist/nix-agent-sandbox/issues/16)) ([b13c890](https://github.com/dryvist/nix-agent-sandbox/commit/b13c89095aa75169b38b7aad63967b82531f7896))
* **dispatch:** add a check verb and alert on missing credential files ([#72](https://github.com/dryvist/nix-agent-sandbox/issues/72)) ([fcae8b5](https://github.com/dryvist/nix-agent-sandbox/commit/fcae8b54b92e9b2077c6ed14ea9377d4552403f4))
* **dispatch:** add qwen-code batch tool and cursor-agent batch key ([#77](https://github.com/dryvist/nix-agent-sandbox/issues/77)) ([ed12bc5](https://github.com/dryvist/nix-agent-sandbox/commit/ed12bc5563a9a00559a651c69eac314d40b08431))
* **egress:** allow provider downloads ([#54](https://github.com/dryvist/nix-agent-sandbox/issues/54)) ([9151b1b](https://github.com/dryvist/nix-agent-sandbox/commit/9151b1b0a87e720d04e5df38309485d868df394f))
* **image:** add OpenCode and Cursor Agent ([#46](https://github.com/dryvist/nix-agent-sandbox/issues/46)) ([9632563](https://github.com/dryvist/nix-agent-sandbox/commit/9632563c8d8f3d85c9c4b811180a2329032b9373))
* initial scaffold - agent image, dispatch CLI, egress allowlist ([b256999](https://github.com/dryvist/nix-agent-sandbox/commit/b2569991e3fbc4ed2b3409aac647a331dd110209))
* OpenBao task profiles, GitHub App tokens, egress-proxied remote runs ([7f0f5b5](https://github.com/dryvist/nix-agent-sandbox/commit/7f0f5b5494d1dd7078ddcaf7545e5913c07b6217))
* repo groups + agent sweep fan-out ([#11](https://github.com/dryvist/nix-agent-sandbox/issues/11)) ([5c7d56f](https://github.com/dryvist/nix-agent-sandbox/commit/5c7d56f2d22e14c5d18c7006cd4b1014d6d9b548))
* reuse one dispatcher session for jobs ([#43](https://github.com/dryvist/nix-agent-sandbox/issues/43)) ([dfea2a8](https://github.com/dryvist/nix-agent-sandbox/commit/dfea2a833cec02f9b96b284c26dc0cf997ba8789))
* **zcode-job:** add --tool option to start ([#81](https://github.com/dryvist/nix-agent-sandbox/issues/81)) ([e222804](https://github.com/dryvist/nix-agent-sandbox/commit/e2228047a450a37b941d74543e5be82ce686f3a5))
* **zcode-job:** add the restricted SSH offload client ([#40](https://github.com/dryvist/nix-agent-sandbox/issues/40)) ([75a5134](https://github.com/dryvist/nix-agent-sandbox/commit/75a51340aab8d0c820f9f034fa5a11755f1703d7))
* **zcode:** add persistent Web runtime ([#42](https://github.com/dryvist/nix-agent-sandbox/issues/42)) ([82d44e9](https://github.com/dryvist/nix-agent-sandbox/commit/82d44e91da62f4b5f0abbfa67556d2bc4ebce53b))


### Bug Fixes

* **agent-cli,entrypoint:** canary follow-ups — codex repo-check, dead-cred guard, portable epoch ([#10](https://github.com/dryvist/nix-agent-sandbox/issues/10)) ([aa05c50](https://github.com/dryvist/nix-agent-sandbox/commit/aa05c507aecede9764e1dcf9f11b3a1098d56e1b))
* **agent-cli:** mint GitHub write tokens on the launcher, not in-container ([47d34a4](https://github.com/dryvist/nix-agent-sandbox/commit/47d34a4c104fed650b77fd76e6ee349da11aa396))
* **agent-cli:** remove orphaned container when OAuth injection fails ([#14](https://github.com/dryvist/nix-agent-sandbox/issues/14)) ([5a117ee](https://github.com/dryvist/nix-agent-sandbox/commit/5a117ee330106fe957fa5cad7ffb178dba00a549))
* **agent-cli:** string-form github-write mint params — list/number shape is denied ([#6](https://github.com/dryvist/nix-agent-sandbox/issues/6)) ([f82ed35](https://github.com/dryvist/nix-agent-sandbox/commit/f82ed3543b36ab7b9fe8e8dbbbbf50c397bd6621))
* **agent:** align sweep help with eight-run default ([b95e5ae](https://github.com/dryvist/nix-agent-sandbox/commit/b95e5aed0ef454e0374f3d569d13ed904a46ceff))
* **ci:** focus pull request flake checks ([#65](https://github.com/dryvist/nix-agent-sandbox/issues/65)) ([ed6a23d](https://github.com/dryvist/nix-agent-sandbox/commit/ed6a23db42fa00352798bca0c63207fd28b74b36))
* **flake:** repin nix-ai input to main ([#7](https://github.com/dryvist/nix-agent-sandbox/issues/7)) ([17758a4](https://github.com/dryvist/nix-agent-sandbox/commit/17758a4c0733d5fe01cfb8a6d8221daf70a5348f))
* make zcode-job help config-free ([43f8141](https://github.com/dryvist/nix-agent-sandbox/commit/43f8141613de6b15e8b69f264a45ebec2f92773e))
* make zcode-job help config-free ([f885685](https://github.com/dryvist/nix-agent-sandbox/commit/f885685cf3370e77418b27ac56e903937734849a))


### Refactoring

* take run credentials from the caller's environment ([ed5cb73](https://github.com/dryvist/nix-agent-sandbox/commit/ed5cb730f9cba2d4caa90e37dc9f8e9ce172b604))
