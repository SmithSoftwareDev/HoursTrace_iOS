# HoursTrace licensing and provenance

**SPDX-License-Identifier: AGPL-3.0-only**

The GNU Affero General Public License, version 3 only, applies to HoursTrace as a whole, including the app, portable Swift package, tests, project materials and project assets to the extent rights apply. See the [complete license](../LICENSE). The sample notice in its appendix does not grant an option to choose a later version of the license. There is no dual-license offer or Apple distribution exception.

## Effective revision and earlier grants

The transition on the HoursTrace lineage takes effect at the commit **License HoursTrace under AGPL-3.0-only and retain the SplitHours MIT notice**, the direct child of `c46faaac91bdbd4ec94b3901683261b155bbe873` introducing [NOTICES/MIT-SplitHours.txt](../NOTICES/MIT-SplitHours.txt). Identify it in a full checkout with `git log --diff-filter=A --format=%H -- NOTICES/MIT-SplitHours.txt`.

Earlier MIT grants continue for material received under them. Preserve the complete historical copyright, permission and warranty notice with copies or substantial portions, including binary distributions. Smith Software Development is the developer brand. The historical notice is unchanged.

On a separate lineage [76c061e](https://github.com/SmithSoftwareDev/HoursTrace_iOS/commit/76c061e64c1b12a11dfa1376b35a4d240687677f) replaced only the Phase 3 license text. Its README still described MIT. Keep both histories and reconcile the declarations and retained notice when integrating them.

## Owner-provided provenance

The owner confirms that the original SplitHours application was developed exclusively through collaboration with ChatGPT and Codex, with no outside source contributors and no copied or imported third-party application implementation. The owner identifies the existing icon as original or AI-generated and authorizes this version-3-only transition. The v0.1 archive mentioned in the [historical notes](../CHANGES-v0.2.md) is an earlier project snapshot.

These are owner statements. The repository review does not independently establish ownership or copyright protection for each AI-assisted element. No external Swift packages, bundled third-party libraries, custom fonts or copied external implementation were identified.

## Separate terms and distribution

Apple SDKs, frameworks and system symbols remain subject to their own terms. The Swift toolchain, container and Xcode are build tools. GitHub's [checkout](https://github.com/actions/checkout/blob/v7/LICENSE) and [upload-artifact](https://github.com/actions/upload-artifact/blob/v7.0.2/LICENSE) actions are separately MIT-licensed tools. Their implementations are not bundled with the app.

Convey the full license and historical notice, identify the exact modified revision and provide its complete Corresponding Source, including build scripts, at no additional charge. Retain these materials alongside development packages. For any wider distribution, review source delivery and availability, any applicable Installation Information requirements and restrictions under [AGPLv3](https://www.gnu.org/licenses/agpl-3.0.html) §§4–7, 10, 12–14. The app does not offer remote interaction over a network. Review [Apple's agreements](https://developer.apple.com/support/terms/), signing, DRM and usage restrictions separately before considering App Store distribution.
