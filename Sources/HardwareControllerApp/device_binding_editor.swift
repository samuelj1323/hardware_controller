import Foundation
import HardwareControllerCore
import SwiftUI

/// Renders one Driver-described Device setup as a single grouped card of compact
/// Control rows. The live per-Control state lives in the stage above; this
/// surface is settings only, so rows stay dense and share one card.
struct DeviceBindingEditor: View {
  let model: AppModel
  let descriptor: DeviceModelDescriptor
  var profileID: UUID?
  var configurationID: UUID?

  var body: some View {
    VStack(spacing: 0) {
      ForEach(
        Array(descriptor.controls.enumerated()),
        id: \.element.id
      ) { index, control in
        if index > 0 {
          Divider().padding(.horizontal, 16)
        }
        ControlEditorView(
          model: model,
          control: control,
          position: String(format: "%02d", index + 1),
          highlighted: control.visualWeight == .prominent,
          profileID: profileID,
          configurationID: configurationID
        )
      }
    }
    .padding(.vertical, 4)
    .studioCard()
  }
}
