# Historical Core Data store models (IK-1)

`manifest.json` and `Fixtures/*.mom`: every Substrate and User store model a released build shipped,
compiled from the verbatim git blobs. Test target only; the subset the app must recognise ships from
`fearless/Common/Storage/HistoricalStoreModels/App/HistoricalStoreModels/`.

This folder is an Xcode folder reference: files added here are bundled into `fearlessTests` under
`HistoricalStoreModels/` without editing `project.pbxproj`.
