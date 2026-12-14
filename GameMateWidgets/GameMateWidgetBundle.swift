import SwiftUI
import WidgetKit

@main
struct GameMateWidgetBundle: WidgetBundle {
    @WidgetBundleBuilder
    var body: some Widget {
        WhaleNowWidget()
        WhaleLockScreenWidget()
        GameMateFocusLiveActivity()
    }
}