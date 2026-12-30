import SwiftUI
import ScanSpaceKit

/// The "By Room" page: one group per room with its areas, finishes and subtotal.
struct FinishEstimateRoomsView: View {
    let rooms: [FinishEstimateRoomRows]

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
            if rooms.isEmpty {
                RoomListFootnote(text: "No room has a finish yet.")
            }
            ForEach(rooms) { room in
                FinishEstimateRoomBox(room: room)
            }
            if !rooms.isEmpty {
                RoomListFootnote(
                    text: "Room subtotals price the need before rounding. The totals below price whole packs."
                )
            }
        }
    }
}

private struct FinishEstimateRoomBox: View {
    let room: FinishEstimateRoomRows

    var body: some View {
        RetroGroupBox(room.name) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(room.areas) { area in
                        FinishEstimateValueLine(value: area)
                    }
                }
                if let note = room.assumedHeightNote {
                    RetroHint(note)
                }
                if let note = room.missingWallsNote {
                    RetroHint(note)
                }
                ForEach(room.rows) { row in
                    RetroDivider()
                    FinishEstimateRowView(row: row)
                }
                if let subtotal = room.subtotal {
                    RetroDivider()
                    FinishEstimateTotalView(total: subtotal)
                }
            }
        }
    }
}
