import Testing
@testable import DynamicStoryCore

@Test("Core metadata and modes are initialized")
func coreMetadataAndModes() {
    #expect(DynamicStoryCore.supportedRecipeSchemaVersion == 1)
    #expect(WallpaperMode.allCases == [.lighting, .comic])
}
