import AVKit
import Flutter

/// Embed the public system picker. Selection and accessibility are handled
/// by AVKit, while route changes flow back through the shared AVAudioSession.
final class IosRoutePickerFactory: NSObject, FlutterPlatformViewFactory {
    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }

    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64,
                arguments args: Any?) -> FlutterPlatformView {
        IosRoutePicker(frame: frame, dark: (args as? [String: Any])?["dark"] as? Bool == true)
    }
}

private final class IosRoutePicker: NSObject, FlutterPlatformView {
    private let picker: AVRoutePickerView

    init(frame: CGRect, dark: Bool) {
        picker = AVRoutePickerView(frame: frame)
        super.init()
        picker.prioritizesVideoDevices = false
        picker.overrideUserInterfaceStyle = dark ? .dark : .light
        picker.tintColor = .label
        picker.activeTintColor = .systemBlue
    }

    func view() -> UIView { picker }
}
