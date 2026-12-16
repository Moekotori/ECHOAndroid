import 'package:material_ui/material_ui.dart';

import 'onboarding_page.dart';

/// 设置里「再看一遍引导」：应用装配处提供打开方式，设置页只管调用。
class OnboardingReplay extends InheritedWidget {
  const OnboardingReplay({super.key, required this.show, required super.child});

  final VoidCallback show;

  static VoidCallback? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<OnboardingReplay>()?.show;

  @override
  bool updateShouldNotify(OnboardingReplay old) => old.show != show;
}

/// 重看时盖在当前界面上的引导。进出动画由引导页自己画：底色淡入，
/// 结束时回声揭开，所以路由本身不带过渡；[onDone] 由调用方负责关掉路由。
Route<void> onboardingReplayRoute({required ValueChanged<bool> onDone}) =>
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
      pageBuilder: (context, _, _) =>
          OnboardingPage(fadeIn: true, onDone: onDone),
    );
