// Angaro Mail – Widgets für Home- und Sperrbildschirm (iPhone/iPad, ab iOS 17).
// Wird von `dart tool/configure_platforms.dart` nach ios/AngaroWidgets kopiert.
import SwiftUI
import WidgetKit

@main
struct AngaroWidgetsBundle: WidgetBundle {
  var body: some Widget {
    AngaroMailWidget()
    AngaroCalendarWidget()
    AngaroMonthWidget()
  }
}
