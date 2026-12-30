import Foundation

// The full layout validation after every finished edit (ADR 0002, decision 3).
//
// `setLayout` (every finished edit, load, open, undo, redo, catalog reload),
// `planDidChange` and a change of `validatorSettings` call `scheduleValidation()`. The
// validator runs off the main actor (`BlockingWork.run`); a generation counter keeps
// only the newest result, so a slow, older run never overwrites a newer report. With no
// layout open, `validationReport` is `nil`.
extension LayoutEditorViewModel {
    /// Starts validating the open layout with `validatorSettings`.
    func scheduleValidation() {
        validationGeneration += 1
        let generation = validationGeneration
        guard layout != nil else {
            if validationReport != nil { validationReport = nil }
            return
        }
        let input = LayoutValidationInput(plan: plan, resolved: resolution.placements, settings: validatorSettings)
        let validator = self.validator
        let performance = self.performance
        let placementCount = resolution.placements.count
        let task = Task { [weak self] in
            let result = await LayoutEditorViewModel.run {
                performance.measure(.layoutValidation, count: placementCount) { validator.validate(input) }
            }
            guard let self else { return }
            self.validationTasks[generation] = nil
            guard generation == self.validationGeneration, self.layout != nil else { return }
            switch result {
            case .success(let report):
                if self.validationReport != report { self.validationReport = report }
            case .failure:
                // `validate` does not throw; only a cancelled run lands here. Keep the last report.
                break
            }
        }
        validationTasks[generation] = task
    }

    /// Suspends until every validation started so far (and any started meanwhile)
    /// finished. For tests and callers that need the report of the last edit.
    func waitForValidation() async {
        while let task = validationTasks.values.first {
            await task.value
        }
    }
}
