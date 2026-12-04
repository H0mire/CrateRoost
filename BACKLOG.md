# Backlog

## Launch offloaded apps from Spotlight

**Status** · Planned

An offloaded app or game stays discoverable on the Mac under its familiar name. Opening its entry shows the download size and estimated duration. After confirmation, CrateRoost restores the entire package to an allowed installation path and launches the requested app.

### Flow and acceptance criteria

1. **Discovery.** After offload, Spotlight finds a local launcher with the app's name and a recognizable icon. Verify through Finder and Launch Services which app actually opens. Opening an installed package launches the original app.
2. **Restore confirmation.** Before reading the first archive part, show the app or game name, archive source, destination, GB to transfer, required free space, and estimated total duration. Offer **Download and Launch** and **Cancel**.
3. **Estimation.** Record the byte count and elapsed time of completed restores locally. Estimate from comparable transfers with the same source and destination class, including verification and extraction. With too few comparable measurements, show “No reliable estimate yet.” Once the transfer starts, update time remaining from its measured progress.
4. **One transfer per package.** Additional launch attempts show the transfer already in progress. After cancellation, a disconnected volume, insufficient space, or a damaged archive, the launcher remains available for a retry.
5. **Launch after restore.** Open the app bundle identified by the recipe through Launch Services once integrity checks pass and all components are in place. Multiple launch attempts open the app only once. If launching fails, retry without repeating the transfer.
6. **Mac acceptance test.** Exercise the flow over a NAS with a portable app and a package with a fixed installation path. Cover Spotlight reindexing, restarting the Mac while the package is offloaded, disconnecting the share, duplicate launch requests, and canceling a restore.

### Implementation questions

Test a signed local launcher with its own bundle identifier and a per-package association against Spotlight and Launch Services. It must leave the original app's bundle identifier, document associations, and reserved restore path available to that app. Recipes need an unambiguous relative path to the launchable bundle, including for packages containing multiple apps.
