import Foundation
@testable import Soma
import SwiftData
import XCTest

@MainActor
final class FoodProfileTests: XCTestCase {
    private func makeContainer() throws -> ModelContainer {
        try ModelContainer(
            for: Schema(SomaDataSchema.models),
            configurations: [ModelConfiguration(isStoredInMemoryOnly: true)]
        )
    }

    func testNutritionScalerHandlesSameUnitCrossUnitKJAndPreservesMissingFields() {
        // Single kJ -> kcal conversion
        XCTAssertEqual(FoodProfileNutritionScaler.kilocalories(fromKilojoules: 418.4), 100.0)

        // Same-unit scaling (100 mL -> 480 mL) while fat stays nil
        let ref = FoodProfileNutritionReference(
            referenceAmount: 100,
            referenceUnit: .milliliter,
            servingGrams: 480,
            caloriesPerReference: 44,
            proteinPerReference: 0.8,
            carbsPerReference: 5.0,
            fatPerReference: nil
        )
        let scaled = FoodProfileNutritionScaler.scale(reference: ref, actualAmount: 480, actualUnit: .milliliter)
        XCTAssertEqual(scaled?.calories, 211)
        XCTAssertEqual(scaled?.protein, 3.8)
        XCTAssertEqual(scaled?.carbs, 24.0)
        XCTAssertNil(scaled?.fat)

        // Cross-unit serving -> mL via servingGrams
        let oneCup = FoodProfileNutritionScaler.scale(reference: ref, actualAmount: 1, actualUnit: .serving)
        XCTAssertEqual(oneCup, scaled)

        // Incompatible unit without conversion returns nil instead of guessing
        let incompatible = FoodProfileNutritionScaler.scale(reference: ref, actualAmount: 100, actualUnit: .gram)
        XCTAssertNil(incompatible)
    }

    func testSameNameDifferentVariantNeverAutoMerges() throws {
        let container = try makeContainer()
        let context = container.mainContext

        let first = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: "生椰拿铁",
                variantSpec: "大杯480mL·不另外加糖",
                aliases: ["生椰"],
                referenceAmount: 480,
                referenceUnit: .milliliter,
                servingGrams: 480,
                caloriesPerReference: 210,
                proteinPerReference: 4,
                carbsPerReference: 24,
                fatPerReference: 10,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )
        let second = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: "生椰拿铁",
                variantSpec: "大杯480mL·半糖",
                aliases: [],
                referenceAmount: 480,
                referenceUnit: .milliliter,
                servingGrams: 480,
                caloriesPerReference: 265,
                proteinPerReference: 4,
                carbsPerReference: 38,
                fatPerReference: 10,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )

        XCTAssertTrue(first.created)
        XCTAssertTrue(second.created)
        XCTAssertNotEqual(first.profile.id, second.profile.id)
        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodProfile>()).count, 2)
    }

    func testCoverPhotoUsesIndependentCopyDecoupledFromSourceMeal() throws {
        let container = try makeContainer()
        let context = container.mainContext

        // Create a real stored image via MediaStore (tiny valid 1x1 PNG bytes).
        let pngData = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
        let mealPhotoPath = try MediaStore.saveImage(pngData)
        defer { MediaStore.removeStoredFile(at: mealPhotoPath) }

        let meal = MealEntry(
            mealType: .afternoonSnack,
            title: "无糖希腊酸奶",
            calories: 110,
            protein: 11,
            carbs: 6,
            fat: 4,
            mediaAttachments: [MediaAttachmentReference(kind: .image, path: mealPhotoPath)]
        )
        context.insert(meal)
        try context.save()

        let saved = try FoodProfileStore.saveFromMeal(meal, in: context)
        let coverPath = try XCTUnwrap(saved.profile.coverImagePath)
        XCTAssertNotEqual(coverPath, mealPhotoPath)
        XCTAssertNotNil(MediaStore.url(at: coverPath))

        // Deleting original meal photo must leave FoodProfile cover intact.
        MediaStore.removeStoredFile(at: mealPhotoPath)
        let coverURL = try XCTUnwrap(MediaStore.url(at: coverPath))
        XCTAssertTrue(FileManager.default.fileExists(atPath: coverURL.path))

        // Deleting FoodProfile removes its own cover file cleanly.
        try FoodProfileStore.delete(saved.profile, in: context)
        XCTAssertFalse(FileManager.default.fileExists(atPath: coverURL.path))
    }

    func testUpdateFoodProfileReusesHistoricalTurnPhotoWithoutCreatingNewProfile() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let session = ConversationSession(title: "今日教练")
        context.insert(session)

        let pngData = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
        let yogurtPhoto = try MediaStore.saveImage(pngData)
        let nutPhoto = try MediaStore.saveImage(pngData)
        defer {
            MediaStore.removeStoredFile(at: yogurtPhoto)
            MediaStore.removeStoredFile(at: nutPhoto)
        }

        let earlierTurnID = UUID()
        let earlierMessage = CoachMessage(
            date: Date().addingTimeInterval(-300),
            sessionID: session.id,
            isFromCoach: false,
            text: "希腊酸奶和每日坚果",
            mediaKind: .image,
            mediaPath: yogurtPhoto,
            mediaAttachments: [
                MediaAttachmentReference(kind: .image, path: yogurtPhoto),
                MediaAttachmentReference(kind: .image, path: nutPhoto)
            ],
            turnID: earlierTurnID
        )
        context.insert(earlierMessage)

        let created = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: "每日坚果",
                variantSpec: "25g 小包",
                aliases: ["坚果"],
                referenceAmount: 25,
                referenceUnit: .gram,
                servingGrams: 25,
                caloriesPerReference: 128,
                proteinPerReference: 3.2,
                carbsPerReference: 6.0,
                fatPerReference: 7.6,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )
        XCTAssertNil(created.profile.coverImagePath)

        // Updating without an existing food_profile_id must fail (cannot silently create).
        let textOnlySource = TypedAgentToolSource(
            text: "把每日坚果的封面换成刚才那张坚果图",
            date: .now,
            explicitOccurredAt: nil,
            sessionID: session.id,
            turnID: UUID(),
            mediaKind: .none,
            mediaPath: nil,
            mediaAttachments: []
        )
        let missingIDResult = ConversationRecorder.updateFoodProfile(
            AgentToolArguments(canonicalName: "每日坚果"),
            source: textOnlySource,
            in: context
        )
        XCTAssertFalse(missingIDResult.ok)

        // Updating existing profile with source_turn_id + source_image_index binds historical photo #2 as independent cover!
        let updateResult = ConversationRecorder.updateFoodProfile(
            AgentToolArguments(
                sourceImageIndex: 2,
                sourceTurnID: earlierTurnID.uuidString,
                foodProfileID: created.profile.businessID
            ),
            source: textOnlySource,
            in: context
        )
        XCTAssertTrue(updateResult.ok, updateResult.message)
        let cover = try XCTUnwrap(created.profile.coverImagePath)
        defer { MediaStore.removeStoredFile(at: cover) }
        XCTAssertNotEqual(cover, nutPhoto)
        XCTAssertNotEqual(cover, yogurtPhoto)

        let searchResult = ConversationRecorder.searchFoodProfiles(
            AgentToolArguments(query: "坚果"),
            in: context
        )
        XCTAssertTrue(searchResult.ok)
        guard case let .object(root)? = searchResult.data,
              case let .array(items)? = root["items"],
              case let .object(first)? = items.first
        else {
            return XCTFail("Expected food profile search hit")
        }
        XCTAssertEqual(first["canonical_name"], .string("每日坚果"))
        XCTAssertEqual(first["has_cover_photo"], .bool(true))
    }

    func testProposeFoodProfileResolvesCrossTurnItemPhotoWithoutWritingAndSuppressesDuplicates() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let session = ConversationSession(title: "今日教练")
        context.insert(session)

        let pngData = Data([
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
            0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
            0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
            0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
            0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
            0x44, 0xAE, 0x42, 0x60, 0x82
        ])
        let milkPhoto = try MediaStore.saveImage(pngData)
        let breadPhoto = try MediaStore.saveImage(pngData)
        defer {
            MediaStore.removeStoredFile(at: milkPhoto)
            MediaStore.removeStoredFile(at: breadPhoto)
        }

        // Turn 1: user uploads milk carton (#1) + bread rolls (#2).
        let turn1User = CoachMessage(
            date: Date().addingTimeInterval(-60),
            sessionID: session.id,
            isFromCoach: false,
            text: "",
            mediaKind: .image,
            mediaPath: milkPhoto,
            mediaAttachments: [
                MediaAttachmentReference(kind: .image, path: milkPhoto),
                MediaAttachmentReference(kind: .image, path: breadPhoto)
            ]
        )
        context.insert(turn1User)
        try context.save()

        // Turn 2: user answers clarifying questions with text only (no attachments).
        let turn2Source = TypedAgentToolSource(
            text: "整盒 220 mL 都喝了，普通小餐包没有馅",
            date: .now,
            explicitOccurredAt: nil,
            sessionID: session.id,
            turnID: UUID(),
            mediaKind: .none,
            mediaPath: nil,
            mediaAttachments: []
        )
        let proposalResult = FoodProfileDraftTool.propose(
            AgentToolArguments(
                protein: 3.2,
                carbs: 5.0,
                fat: 1.3,
                canonicalName: "低脂无乳糖牛奶",
                variantSpec: "220 mL 盒装",
                referenceAmount: 100,
                referenceUnit: "mL",
                servingGrams: 220,
                kilojoules: 188,
                sourceImageIndex: 1
            ),
            source: turn2Source,
            in: context
        )

        XCTAssertTrue(proposalResult.ok)
        XCTAssertEqual(proposalResult.code, FoodProfileDraftPayload.code)
        // Proposal must NOT write FoodProfile before user confirmation.
        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodProfile>()).count, 0)

        let payload = try XCTUnwrap(FoodProfileDraftPayload.from(proposalResult))
        XCTAssertEqual(payload.canonicalName, "低脂无乳糖牛奶")
        XCTAssertEqual(payload.variantSpec, "220 mL 盒装")
        XCTAssertEqual(payload.caloriesPerReference, 44.9)
        XCTAssertEqual(payload.servingGrams, 220)
        // Only the milk photo (#1) is attached, excluding the bread photo (#2).
        XCTAssertEqual(payload.sourceImagePaths, [milkPhoto])

        // Confirming the card saves the FoodProfile with an independent cover copy.
        let saved = try FoodProfileStore.saveOrUpdate(payload.saveInput(), in: context)
        XCTAssertTrue(saved.created)
        let savedCover = try XCTUnwrap(saved.profile.coverImagePath)
        defer { MediaStore.removeStoredFile(at: savedCover) }
        XCTAssertNotEqual(savedCover, milkPhoto)

        // Proposing the exact same product again must not emit a duplicate draft card.
        let duplicateResult = FoodProfileDraftTool.propose(
            AgentToolArguments(
                canonicalName: "低脂无乳糖牛奶",
                variantSpec: "220 mL 盒装",
                referenceAmount: 100,
                referenceUnit: "mL",
                kilojoules: 188
            ),
            source: turn2Source,
            in: context
        )
        XCTAssertTrue(duplicateResult.ok)
        XCTAssertNil(FoodProfileDraftPayload.from(duplicateResult))
    }

    func testLaterFoodProfileDraftReplacesEarlierDraftOfSameVariant() throws {
        let first = FoodProfileDraftPayload(
            canonicalName: "示例每日坚果",
            variantSpec: "25g",
            aliases: [],
            referenceAmount: 100,
            referenceUnit: .gram,
            servingGrams: 25,
            caloriesPerReference: 500,
            proteinPerReference: 10,
            carbsPerReference: 20,
            fatPerReference: 40,
            barcode: nil,
            notes: "",
            sourceImagePaths: ["demo/first.jpg"]
        )
        let corrected = FoodProfileDraftPayload(
            canonicalName: "示例每日坚果",
            variantSpec: "25g",
            aliases: [],
            referenceAmount: 100,
            referenceUnit: .gram,
            servingGrams: 25,
            caloriesPerReference: 612,
            proteinPerReference: 11.3,
            carbsPerReference: 28.4,
            fatPerReference: 50.3,
            barcode: nil,
            notes: "",
            sourceImagePaths: ["demo/first.jpg"]
        )
        let items = try [first, corrected].enumerated().map { index, payload in
            let encoded = try JSONEncoder().encode(payload)
            let data = try JSONDecoder().decode(AgentJSONValue.self, from: encoded)
            let result = AgentToolResult(
                ok: true,
                code: FoodProfileDraftPayload.code,
                message: "draft",
                data: data
            )
            return AgentTurnItem(
                sequence: index + 1,
                kind: .tool,
                status: .succeeded,
                title: "推荐常吃标品",
                output: AgentTraceText.json(result)
            )
        }

        let drafts = FoodProfileDraftPayload.from(items: items)
        XCTAssertEqual(drafts.count, 1)
        XCTAssertEqual(drafts.first?.proteinPerReference, 11.3)
        XCTAssertEqual(drafts.first?.fatPerReference, 50.3)
        XCTAssertEqual(drafts.first?.carbsPerReference, 28.4)
    }

    func testSameTurnKeepsSeparateDraftsForDifferentPackagedFoods() throws {
        let oats = FoodProfileDraftPayload(
            canonicalName: "示例燕麦片",
            variantSpec: "袋装",
            aliases: [],
            referenceAmount: 100,
            referenceUnit: .gram,
            servingGrams: 40,
            caloriesPerReference: 380,
            proteinPerReference: 12,
            carbsPerReference: 60,
            fatPerReference: 8,
            barcode: nil,
            notes: "",
            sourceImagePaths: []
        )
        let soy = FoodProfileDraftPayload(
            canonicalName: "示例豆乳",
            variantSpec: "盒装",
            aliases: [],
            referenceAmount: 100,
            referenceUnit: .milliliter,
            servingGrams: 250,
            caloriesPerReference: 54,
            proteinPerReference: 3.6,
            carbsPerReference: 4.8,
            fatPerReference: 1.8,
            barcode: nil,
            notes: "",
            sourceImagePaths: []
        )
        let items = try [oats, soy].enumerated().map { index, payload in
            let encoded = try JSONEncoder().encode(payload)
            let data = try JSONDecoder().decode(AgentJSONValue.self, from: encoded)
            let result = AgentToolResult(
                ok: true,
                code: FoodProfileDraftPayload.code,
                message: "draft",
                data: data
            )
            return AgentTurnItem(
                sequence: index + 1,
                kind: .tool,
                status: .succeeded,
                title: "推荐常吃标品",
                output: AgentTraceText.json(result)
            )
        }

        let drafts = FoodProfileDraftPayload.from(items: items)
        XCTAssertEqual(drafts.map(\.canonicalName), ["示例燕麦片", "示例豆乳"])
    }

    func testLaterSessionMessageOwnsTheOnlyActionableDraftOfSameVariant() {
        let firstMessage = UUID()
        let secondMessage = UUID()
        let visible = FoodProfileDraftSessionVisibility.visibleKeysByMessageID(
            occurrences: [
                .init(messageID: firstMessage, variantIdentityKey: "yogurt|100ml"),
                .init(messageID: secondMessage, variantIdentityKey: "yogurt|100ml")
            ]
        )

        XCTAssertNil(visible[firstMessage])
        XCTAssertEqual(visible[secondMessage], ["yogurt|100ml"])
    }

    func testProposeFoodProfileReturnsExistingIDInsteadOfANewDraft() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let saved = try FoodProfileStore.saveOrUpdate(
            FoodProfileStore.SaveInput(
                canonicalName: "示例酸奶",
                variantSpec: "杯装",
                aliases: [],
                referenceAmount: 100,
                referenceUnit: .milliliter,
                servingGrams: nil,
                caloriesPerReference: 80,
                proteinPerReference: 3,
                carbsPerReference: 12,
                fatPerReference: 2,
                barcode: nil,
                notes: "",
                sourceAttachments: []
            ),
            in: context
        )
        let profileID = try XCTUnwrap(saved.profile.businessID)

        let result = FoodProfileDraftTool.propose(
            AgentToolArguments(
                canonicalName: "示例酸奶",
                variantSpec: "杯装",
                referenceAmount: 100,
                referenceUnit: "mL",
                servingGrams: 135
            ),
            source: TypedAgentToolSource(
                text: "每份是135ml",
                date: .now,
                explicitOccurredAt: nil,
                sessionID: UUID(),
                turnID: UUID(),
                mediaKind: .none,
                mediaPath: nil,
                mediaAttachments: []
            ),
            in: context
        )

        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.code, "food_profile_exists")
        XCTAssertNil(FoodProfileDraftPayload.from(result))
        XCTAssertEqual(try context.fetch(FetchDescriptor<FoodProfile>()).count, 1)
        XCTAssertEqual(saved.profile.businessID, profileID)
        XCTAssertNil(saved.profile.servingGrams)
    }
}
