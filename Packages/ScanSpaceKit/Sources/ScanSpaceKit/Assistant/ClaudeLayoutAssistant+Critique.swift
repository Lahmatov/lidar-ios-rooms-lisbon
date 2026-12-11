import Foundation

// "Critique my layout": one request without tools; the answer is plain text (light
// markdown) that the UI renders with `AssistantMarkdown`. Nothing is changed.
extension ClaudeLayoutAssistant {
    public func critiqueLayout(
        _ request: LayoutCritiqueRequest,
        progress: @escaping LayoutAssistantProgressHandler
    ) async throws -> LayoutCritique {
        try Self.requireRooms(in: request.plan)
        let resolution = LayoutMath.resolve(request.layout, catalog: request.catalog)
        guard !resolution.placements.isEmpty else { throw LayoutAssistantError.emptyLayout }

        let refs = LayoutAssistantPromptBuilder.refs(plan: request.plan, catalog: request.catalog, baseLayout: request.layout)
        let input = LayoutValidationInput(
            plan: request.plan,
            placements: Self.critiquePlacements(resolution.placements, layout: request.layout, refs: refs),
            settings: request.settings,
            featureLabels: refs.featureLabels(for: request.plan)
        )
        let validator = self.validator
        let report = try await BlockingWork.run { validator.validate(input) }

        try Task.checkCancellation()
        await progress(.critiquing)
        let turn = try await client.createMessage(
            LayoutAssistantPromptBuilder.critiqueRequest(request, refs: refs, report: report)
        )
        // A tool call the model made anyway is ignored: only the text is used.
        let text = Self.critiqueText(from: turn.text)
        guard !text.isEmpty else { throw LayoutAssistantError.emptyAnswer }
        return LayoutCritique(text: text, report: report, language: request.language)
    }

    /// The resolved placements labelled like the layout JSON in the critique prompt:
    /// `placement <n> (i7 "MALM bed")`, where `n` is the position in the WHOLE layout
    /// (placements whose item is missing keep their number), so the findings and the
    /// JSON's `"n"` refer to the same piece.
    // NOTE: deliberately not `LayoutValidationInput(plan:resolved:…)`, which numbers by
    // the position among the resolved placements only and so disagrees with the JSON's
    // `"n"` as soon as one item is missing from the catalog.
    static func critiquePlacements(
        _ resolved: [ResolvedPlacement],
        layout: FurnitureLayout,
        refs: LayoutAssistantRefs
    ) -> [LayoutValidationPlacement] {
        var indexByID: [UUID: Int] = [:]
        for (index, placement) in layout.placements.enumerated() where indexByID[placement.id] == nil {
            indexByID[placement.id] = index
        }
        var labelled: [LayoutValidationPlacement] = []
        for (position, entry) in resolved.enumerated() {
            let index = indexByID[entry.placement.id] ?? position
            let label = refs.placementLabel(index: index, item: entry.item)
            labelled.append(LayoutValidationPlacement(placement: entry.placement, item: entry.item, modelLabel: label))
        }
        return labelled
    }

    /// The model's answer without control characters (newlines and tabs are kept, so
    /// `\r\n` becomes `\n`), trimmed and capped at `LayoutAssistantLimits.maxCritiqueLength`.
    static func critiqueText(from raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let isKept = scalar == "\n" || scalar == "\t"
            if isKept || !CharacterSet.controlCharacters.contains(scalar) {
                scalars.append(scalar)
            }
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        let capped = String(cleaned.prefix(LayoutAssistantLimits.maxCritiqueLength))
        return capped.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
