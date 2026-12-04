# CrateRoost

CrateRoost manages related folders as a single package on macOS. A package can contain an app, an SDK, a virtual disk, models, runtimes, or your own data. Its recipe defines where the archive can be stored and where the package can be restored.

## Library and package sizes

Use **Sort by** above the package list to order packages by **Name**, **Last used**, or **Size**. Name sorting takes numbers into account. Last used shows the most recent use Spotlight reports for any component. Size uses the measured installation size or, for an offloaded package, the archive size. The selected date or size appears below each package name. The arrow reverses the order. Unknown values appear last in either direction. CrateRoost remembers your selection.

When offloading, CrateRoost records the last-use date in the local library if one is available. Older archives and data packages without a Spotlight record may have no date.

The sidebar shows the total size of fully measured packages on the internal drive and the portion that passed structural checks. Measurement runs in the background. Use the refresh button next to the total to repeat it. Select a package to see its size and the share used by each component. Hard links to the same file count once, even across packages. Sparse files count by allocated blocks. APFS clones and snapshots may share blocks, so the space actually freed can differ.

Packages with unreadable directories, files owned by another user, or special files show a warning. A fully measured but blocked package contributes only to the overall total. CrateRoost checks for running apps and open files at transfer time. External installations, archives, linked data, and unselected optional folders are excluded from the internal total.

## Package discovery

- **Apps.** CrateRoost verifies the installation path, bundle identifier, and executable of known apps, including Android Studio, DAZ Studio, GIMP, OBS Studio, and VLC. See the [app catalog](Sources/RoostCore/AppCatalog.swift).
- **Standalone data.** Rules match known locations and on-disk markers, such as a CrossOver bottle's configuration and registry, a Rust toolchain manifest, or a Homebrew installation receipt. Shared runtimes can be managed independently of their consumers. See the [data catalog](Sources/RoostCore/DataCatalog.swift).
- **Optional related data.** **Related data** shows the path, size when available, and reason for each match. OBS profiles and scene collections have dedicated folder rules. General Application Support suggestions match the bundle identifier or app name. Select folders individually. CrateRoost checks them again before offloading and excludes recognized cache folders, overlapping packages, and ambiguous matches when another copy of the app is known. A package with selected optional data restores to its original paths.
- **Shared and external data.** The default Android SDK and content libraries configured in DAZ Studio appear as references with their drive type. Use **Measure Size…** and select the indicated folder to record its size. The last measurement includes a timestamp. **Including linked data** combines the package size and its measured references across drives. An internal SDK can also be a package of its own. Discovery excludes global cache directories.

## NAS archive folder

Open **CrateRoost → Settings…** (⌘,) and select a writable folder on a mounted network share. CrateRoost preselects **NAS** for eligible packages and shows the destination before transfer. Recipes that restrict archive folders expose only their allowed destinations. Existing archives keep their locations. **Clear Selection** restores the folder prompt for each NAS transfer.

## Offload and restore Unity

1. Quit Unity Editor and Unity Hub.
2. Select an installed editor version in CrateRoost. Its version folder contains the editor, Hub metadata, and installed build modules, including bundled SDKs. Expand **Build modules** to see the selections recorded in `modules.json`.
3. Choose **NAS** and confirm the archive destination. CrateRoost removes the local version folder after transferring and verifying it.
4. To use the editor again, mount the archive volume and choose **Restore Package**. The editor returns to its original Unity Hub path. Projects, shared tools, Unity Hub, and licenses are outside the scope of this recipe.

## Transfers and disk space

The progress display shows the current phase, throughput in MB/s, and estimated time remaining for the data phases. During offload, the estimate includes reading the archive back for checksum verification. CrateRoost estimates the TAR stream size while inspecting the source and uses the actual part sizes once the archive exists. The final source checks and cleanup appear by name.

The macOS system archiver pipes an uncompressed PAX/TAR stream directly to the destination. CrateRoost writes numbered parts of up to 64 MiB per component. This consolidates small files for NAS transfers without creating an intermediate archive on the source drive. Both volumes must be mounted on the Mac.

CrateRoost computes SHA-256 for each part as it writes, then reads the part back to verify it. It checks source inodes, file types, modes, sizes, and timestamps for changes. Before the first deletion, it renames all components and checks again for open files and changes. During restore, each part is authenticated before extraction. Temporary installation folders sit next to their final paths and are renamed into place. A successful restore removes the old archive.

The destination needs room for the entire archive or installation. If source and destination share a volume, both copies must fit there during verification. Moving an archive between destinations copies its parts directly without extraction.

### Hard links shared outside a component

When a component contains a hard link to a file also linked outside it, CrateRoost creates an additional link in a private folder next to the component. The folder name starts with `.crateroost-links-`. The file continues to occupy space on the source volume. Its contents are also captured in the archive. The NAS itself does not need hard-link support.

On restore, CrateRoost reconnects the package paths to the original file. Edits made through another link while the package was offloaded become visible in the restored package. Other links may be renamed or removed. If an app replaces its directory entry with a new file, the package still refers to the original file. Restoration uses the original installation paths and volume. If the private link is missing or has been replaced, restoration stops and the archive is retained. A successful restore removes CrateRoost's additional links.

## Custom packages

Choose **Add Package → Add Folder as Package…** to manage a folder at its original path. Use **Import Recipe…** for multiple components or destination restrictions. The [Unity example](Recipes/unity-example.json) shows the JSON format.

| Field | Meaning |
| --- | --- |
| `id`, `title` | Unique package identifier and display name |
| `components` | Existing directories on the internal drive to manage together. An app bundle counts as a directory. |
| `archives` | Allowed storage types from `internalDisk`, `externalDisk`, and `nas` |
| `archiveFolders` | Optional mapping from storage type to absolute destination folders. The app offers only the listed folders for that type. |
| `externalInstall` | Allows a portable package to be restored to an external APFS or HFS+ drive. The internal original path is always an installation option. |
| `externalFolders` | Optional list of allowed external base folders. CrateRoost installs under `CrateRoost Installed/<id>/<index>/<component name>` within the selected folder. |
| `scopeNote` | Optional description of what the package includes |
| `closeApps` | Bundle identifiers of apps that must quit before offload or restore |

Source folders can reside under `/Applications`, `~/Applications`, `~/Library/Application Support`, `~/CrateRoost Packages`, `~/Documents`, `~/Projects`, and `~/Datasets`. Sources elsewhere are restricted to the paths covered by the data catalog. Imported recipes are data files and cannot execute scripts. Manage shared dependencies separately. CrateRoost rejects overlapping package folders, files owned by other users, nested mounts, and special files. Recipe authors must verify portability before enabling external installation. The app runs with standard user privileges.

## Interrupted transfers and recovery

The local library, including checksums, resides in `~/Library/Application Support/CrateRoost`. An exclusive lock prevents concurrent app instances. Choose **Resume Transfer** to continue an interrupted operation. An incomplete archive is rebuilt at the selected destination. A partly extracted component folder is rebuilt on retry. Existing unrelated installations are never overwritten.

An archive also contains `receipt.json` and the numbered TAR parts. For manual recovery, verify the part checksums against a trusted copy of the receipt. In a new, empty destination folder, pipe one component's parts in numerical order into `tar --mac-metadata -xpf -` on macOS. Archives contain copies of all included data, including sensitive files stored inside package folders.

See the [backlog](BACKLOG.md) for planned features.

## Build and test

Requires macOS 14 or later and Xcode with Swift 5.9 or later. There are no external Swift package dependencies.

```sh
swift test
./scripts/build-app.sh
open dist/CrateRoost.app
```

Local builds use an ad-hoc signature. Set `CODE_SIGN_IDENTITY` to sign with an available identity. Public binary distribution also requires a suitable Developer ID and notarization.

To include hardware tests, point `ROOST_TEST_EXTERNAL` and `ROOST_TEST_NAS` at writable directories on the mounted external drive and network share, then run `swift test`. The tests create their own temporary folders. When VLC is installed at `/Applications/VLC.app`, an additional test transfers a copy through the NAS to the external drive, checks its code signature, and runs its version command. Quit VLC before running that test.

Released under the [MIT License](LICENSE).
