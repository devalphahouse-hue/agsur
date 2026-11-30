import 'dart:async';
import '/pages/finance/finance_widget.dart';
import '/pages/prospecting/prospecting_widget.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '/backend/schema/structs/index.dart';
import '/backend/supabase/supabase.dart';

import '/auth/base_auth_user_provider.dart';

import '/core_ui/app_asset_image.dart';
import '/core_ui/app_shell.dart';
import '/security/access_control.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';

import '/index.dart';

export 'package:go_router/go_router.dart';
export 'serialization_util.dart';

const kTransitionInfoKey = '__transition_info__';

GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

class AppStateNotifier extends ChangeNotifier {
  AppStateNotifier._();

  static AppStateNotifier? _instance;
  static AppStateNotifier get instance => _instance ??= AppStateNotifier._();

  BaseAuthUser? initialUser;
  BaseAuthUser? user;
  bool showSplashImage = true;
  String? _redirectLocation;

  /// Determines whether the app will refresh and build again when a sign
  /// in or sign out happens. This is useful when the app is launched or
  /// on an unexpected logout. However, this must be turned off when we
  /// intend to sign in/out and then navigate or perform any actions after.
  /// Otherwise, this will trigger a refresh and interrupt the action(s).
  bool notifyOnAuthChange = true;

  bool get loading => user == null || showSplashImage;
  bool get loggedIn => user?.loggedIn ?? false;
  bool get initiallyLoggedIn => initialUser?.loggedIn ?? false;
  bool get shouldRedirect => loggedIn && _redirectLocation != null;

  String getRedirectLocation() => _redirectLocation!;
  bool hasRedirect() => _redirectLocation != null;
  void setRedirectLocationIfUnset(String loc) => _redirectLocation ??= loc;
  void clearRedirectLocation() => _redirectLocation = null;

  /// Mark as not needing to notify on a sign in / out when we intend
  /// to perform subsequent actions (such as navigation) afterwards.
  void updateNotifyOnAuthChange(bool notify) => notifyOnAuthChange = notify;

  void update(BaseAuthUser newUser) {
    final shouldUpdate =
        user?.uid == null || newUser.uid == null || user?.uid != newUser.uid;
    initialUser ??= newUser;
    user = newUser;
    // Refresh the app on auth change unless explicitly marked otherwise.
    // No need to update unless the user has changed.
    if (notifyOnAuthChange && shouldUpdate) {
      notifyListeners();
    }
    // Once again mark the notifier as needing to update on auth change
    // (in order to catch sign in / out events).
    updateNotifyOnAuthChange(true);
  }

  void stopShowingSplashImage() {
    showSplashImage = false;
    notifyListeners();
  }
}

GoRouter createRouter(AppStateNotifier appStateNotifier) => GoRouter(
      initialLocation: '/',
      debugLogDiagnostics: true,
      refreshListenable: appStateNotifier,
      navigatorKey: appNavigatorKey,
      // HARDENING MANUAL — não regerar.
      // '/' e qualquer rota não-encontrada NUNCA devem construir
      // HomePageWidget direto (ele depende do AppShell do ShellRoute);
      // sem o redirect a tela aparece sem menu/topbar.
      //
      // Race de cold-start: no primeiro frame após reabrir o navegador,
      // `appStateNotifier.user` ainda é null (o `userStream` só emite no
      // próximo microtask). Mas `SupaFlow.client.auth.currentUser` já está
      // preenchido logo depois de `SupaFlow.initialize()` em `main()`.
      // Usar os dois como fonte da verdade evita o usuário logado cair em
      // /login (ou ver a Home sem shell, dependendo da versão cacheada).
      // HARDENING MANUAL — gate de autenticação GLOBAL (não regerar).
      // Todo o painel exige sessão Supabase válida. Só /login e
      // /resetPassword são públicas. Qualquer rota protegida acessada sem
      // sessão (deslogado, token expirado/inválido ou sessão revogada)
      // cai para /login. Quando a sessão Supabase é perdida, o userStream
      // emite usuário deslogado, o AppStateNotifier notifica e o router
      // re-avalia este redirect — derrubando o usuário aqui.
      redirect: (context, state) {
        final loc = state.matchedLocation;
        final loggedIn = appStateNotifier.loggedIn ||
            SupaFlow.client.auth.currentUser != null;

        // Rotas acessíveis sem autenticação.
        final publicPaths = <String>{
          LoginWidget.routePath,
          ResetPasswordWidget.routePath,
        };
        final isPublic = publicPaths.contains(loc);

        // Não autenticado tentando rota protegida → login.
        // Guarda o destino para retornar após o login bem-sucedido.
        if (!loggedIn && !isPublic && loc != '/' && loc.isNotEmpty) {
          appStateNotifier.setRedirectLocationIfUnset(state.uri.toString());
          return LoginWidget.routePath;
        }

        if (loc == '/' || loc.isEmpty) {
          return loggedIn
              ? HomePageWidget.routePath
              : LoginWidget.routePath;
        }

        // Já autenticado e em /login (sessão restaurada, race de cold-start
        // ou recém-logado): vai ao destino pretendido salvo, senão à Home.
        if (loc == LoginWidget.routePath && loggedIn) {
          if (appStateNotifier.hasRedirect()) {
            final dest = appStateNotifier.getRedirectLocation();
            appStateNotifier.clearRedirectLocation();
            return dest;
          }
          return HomePageWidget.routePath;
        }
        return null;
      },
      errorBuilder: (context, state) => _ShellRedirectScreen(
        target: _resolveTarget(appStateNotifier),
      ),
      routes: [
        FFRoute(
          name: '_initialize',
          path: '/',
          // Builder de fallback — o redirect acima cobre todos os casos,
          // mas precisamos de algo construído caso o redirect retorne null
          // por race de hot-reload.
          builder: (context, _) => _ShellRedirectScreen(
            target: _resolveTarget(appStateNotifier),
          ),
        ).toRoute(appStateNotifier),
        FFRoute(
          name: LoginWidget.routeName,
          path: LoginWidget.routePath,
          builder: (context, params) => LoginWidget(),
        ).toRoute(appStateNotifier),
        FFRoute(
          name: ResetPasswordWidget.routeName,
          path: ResetPasswordWidget.routePath,
          builder: (context, params) => ResetPasswordWidget(),
        ).toRoute(appStateNotifier),
        ShellRoute(
          builder: (context, state, child) => AppShell(child: child),
          routes: [
        FFRoute(name: ReminderHistoryWidget.routeName, path: ReminderHistoryWidget.routePath, builder: (context, params) => const ReminderHistoryWidget()),
        FFRoute(
          name: HomePageWidget.routeName,
          path: HomePageWidget.routePath,
          requireAuth: true,
          builder: (context, params) => HomePageWidget(),
        ),
        FFRoute(
          name: GuaranteesWidget.routeName,
          path: GuaranteesWidget.routePath,
          builder: (context, params) => GuaranteesWidget(),
        ),
        FFRoute(
          name: ProfileWidget.routeName,
          path: ProfileWidget.routePath,
          builder: (context, params) => ProfileWidget(),
        ),
        FFRoute(
          name: ProfileEditWidget.routeName,
          path: ProfileEditWidget.routePath,
          builder: (context, params) => ProfileEditWidget(),
        ),
        FFRoute(name: FinanceWidget.routeName, path: FinanceWidget.routePath, builder: (context, params) => const FinanceWidget()),
        FFRoute(name: ProspectingWidget.routeName, path: ProspectingWidget.routePath, builder: (context, params) => const ProspectingWidget()),
        FFRoute(
          name: ServicesOfferingWidget.routeName,
          path: ServicesOfferingWidget.routePath,
          builder: (context, params) => ServicesOfferingWidget(),
        ),
        FFRoute(
          name: RegistedAircraftWidget.routeName,
          path: RegistedAircraftWidget.routePath,
          builder: (context, params) => RegistedAircraftWidget(),
        ),
        FFRoute(
          name: CertificatesWidget.routeName,
          path: CertificatesWidget.routePath,
          builder: (context, params) => CertificatesWidget(),
        ),
        FFRoute(
          name: ViewTrackingWidget.routeName,
          path: ViewTrackingWidget.routePath,
          builder: (context, params) => ViewTrackingWidget(
            userAircraftId: params.getParam(
              'userAircraftId',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: AircraftDetailsWidget.routeName,
          path: AircraftDetailsWidget.routePath,
          builder: (context, params) => AircraftDetailsWidget(
            aircraftId: params.getParam(
              'aircraftId',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ClientsWidget.routeName,
          path: ClientsWidget.routePath,
          builder: (context, params) => ClientsWidget(),
        ),
        FFRoute(
          name: ChatWidget.routeName,
          path: ChatWidget.routePath,
          builder: (context, params) => ChatWidget(),
        ),
        FFRoute(
          name: ChatDetailWidget.routeName,
          path: ChatDetailWidget.routePath,
          builder: (context, params) => ChatDetailWidget(
            threadId: params.getParam(
              'threadId',
              ParamType.String,
            ),
            otherName: params.getParam(
              'otherName',
              ParamType.String,
            ),
            otherProfile: params.getParam(
              'otherProfile',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: EmployeesWidget.routeName,
          path: EmployeesWidget.routePath,
          builder: (context, params) => EmployeesWidget(),
        ),
        FFRoute(
          name: PartQuoteWidget.routeName,
          path: PartQuoteWidget.routePath,
          builder: (context, params) => PartQuoteWidget(),
        ),
        FFRoute(
          name: ProfileAnalysisWidget.routeName,
          path: ProfileAnalysisWidget.routePath,
          builder: (context, params) => ProfileAnalysisWidget(),
        ),
        FFRoute(
          name: LeadsWidget.routeName,
          path: LeadsWidget.routePath,
          builder: (context, params) => LeadsWidget(),
        ),
        FFRoute(
          name: SellersWidget.routeName,
          path: SellersWidget.routePath,
          builder: (context, params) => SellersWidget(),
        ),
        FFRoute(
          name: PilotsWidget.routeName,
          path: PilotsWidget.routePath,
          builder: (context, params) => PilotsWidget(),
        ),
        FFRoute(
          name: CreateAircraftWidget.routeName,
          path: CreateAircraftWidget.routePath,
          builder: (context, params) => CreateAircraftWidget(
            aircraftId: params.getParam(
              'aircraftId',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: CreateItemsStandardWidget.routeName,
          path: CreateItemsStandardWidget.routePath,
          builder: (context, params) => CreateItemsStandardWidget(
            categoryId: params.getParam('categoryId', ParamType.String),
          ),
        ),
        FFRoute(
          name: CreateItemsOptionsWidget.routeName,
          path: CreateItemsOptionsWidget.routePath,
          builder: (context, params) => CreateItemsOptionsWidget(
            categoryId: params.getParam('categoryId', ParamType.String),
          ),
        ),
        FFRoute(
          name: CreateCategoryWidget.routeName,
          path: CreateCategoryWidget.routePath,
          builder: (context, params) => CreateCategoryWidget(),
        ),
        FFRoute(
          name: CreateProposalWidget.routeName,
          path: CreateProposalWidget.routePath,
          builder: (context, params) => CreateProposalWidget(),
        ),
        FFRoute(
          name: ProposalsWidget.routeName,
          path: ProposalsWidget.routePath,
          builder: (context, params) => ProposalsWidget(),
        ),
        FFRoute(
          name: ViewEditProposalWidget.routeName,
          path: ViewEditProposalWidget.routePath,
          builder: (context, params) => ViewEditProposalWidget(
            proposalId: params.getParam(
              'proposalId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            companyName: params.getParam(
              'companyName',
              ParamType.String,
            ),
            sellerName: params.getParam(
              'sellerName',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ContractsWidget.routeName,
          path: ContractsWidget.routePath,
          builder: (context, params) => ContractsWidget(),
        ),
        FFRoute(
          name: ViewEditLeadWidget.routeName,
          path: ViewEditLeadWidget.routePath,
          builder: (context, params) => ViewEditLeadWidget(
            leadId: params.getParam(
              'leadId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            fullname: params.getParam(
              'fullname',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: TrackingsWidget.routeName,
          path: TrackingsWidget.routePath,
          builder: (context, params) => TrackingsWidget(),
        ),
        FFRoute(
          name: OficinaWidget.routeName,
          path: OficinaWidget.routePath,
          builder: (context, params) => OficinaWidget(),
        ),
        FFRoute(
          name: OficinaDetailsWidget.routeName,
          path: OficinaDetailsWidget.routePath,
          builder: (context, params) => OficinaDetailsWidget(
            isEdit: params.getParam(
              'isEdit',
              ParamType.bool,
            ),
            userId: params.getParam(
              'userId',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ViewEditPilotsWidget.routeName,
          path: ViewEditPilotsWidget.routePath,
          builder: (context, params) => ViewEditPilotsWidget(
            pilotId: params.getParam(
              'pilotId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            fullname: params.getParam(
              'fullname',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ViewEditSellerWidget.routeName,
          path: ViewEditSellerWidget.routePath,
          builder: (context, params) => ViewEditSellerWidget(
            sellerId: params.getParam(
              'sellerId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            fullname: params.getParam(
              'fullname',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ViewEditEmployeesWidget.routeName,
          path: ViewEditEmployeesWidget.routePath,
          builder: (context, params) => ViewEditEmployeesWidget(
            employeId: params.getParam(
              'employeId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            fullname: params.getParam(
              'fullname',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ViewEditClientWidget.routeName,
          path: ViewEditClientWidget.routePath,
          builder: (context, params) => ViewEditClientWidget(
            leadId: params.getParam(
              'leadId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            fullname: params.getParam(
              'fullname',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: CreateRatesWidget.routeName,
          path: CreateRatesWidget.routePath,
          builder: (context, params) => CreateRatesWidget(
            idFinancialRate: params.getParam(
              'idFinancialRate',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ViewEditRatesWidget.routeName,
          path: ViewEditRatesWidget.routePath,
          builder: (context, params) => ViewEditRatesWidget(),
        ),
        FFRoute(
          name: ViewContractWidget.routeName,
          path: ViewContractWidget.routePath,
          builder: (context, params) => ViewContractWidget(
            proposalId: params.getParam(
              'proposalId',
              ParamType.String,
            ),
            typeAccess: params.getParam(
              'typeAccess',
              ParamType.String,
            ),
            companyName: params.getParam(
              'companyName',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: ViewEditContractTermsWidget.routeName,
          path: ViewEditContractTermsWidget.routePath,
          builder: (context, params) => ViewEditContractTermsWidget(),
        ),
        FFRoute(
          name: CreateContractTermsWidget.routeName,
          path: CreateContractTermsWidget.routePath,
          builder: (context, params) => CreateContractTermsWidget(
            idContractTerms: params.getParam(
              'idContractTerms',
              ParamType.String,
            ),
            type: params.getParam(
              'type',
              ParamType.String,
            ),
          ),
        ),
        FFRoute(
          name: AvailableAircraftsWidget.routeName,
          path: AvailableAircraftsWidget.routePath,
          builder: (context, params) => AvailableAircraftsWidget(),
        ),
          ].map((r) => r.toRoute(appStateNotifier)).toList(),
        ),
      ],
    );

extension NavParamExtensions on Map<String, String?> {
  Map<String, String> get withoutNulls => Map.fromEntries(
        entries
            .where((e) => e.value != null)
            .map((e) => MapEntry(e.key, e.value!)),
      );
}

extension NavigationExtensions on BuildContext {
  void goNamedAuth(
    String name,
    bool mounted, {
    Map<String, String> pathParameters = const <String, String>{},
    Map<String, String> queryParameters = const <String, String>{},
    Object? extra,
    bool ignoreRedirect = false,
  }) =>
      !mounted || GoRouter.of(this).shouldRedirect(ignoreRedirect)
          ? null
          : goNamed(
              name,
              pathParameters: pathParameters,
              queryParameters: queryParameters,
              extra: extra,
            );

  void pushNamedAuth(
    String name,
    bool mounted, {
    Map<String, String> pathParameters = const <String, String>{},
    Map<String, String> queryParameters = const <String, String>{},
    Object? extra,
    bool ignoreRedirect = false,
  }) =>
      !mounted || GoRouter.of(this).shouldRedirect(ignoreRedirect)
          ? null
          : pushNamed(
              name,
              pathParameters: pathParameters,
              queryParameters: queryParameters,
              extra: extra,
            );

  void safePop() {
    // If there is only one route on the stack, navigate to the initial
    // page instead of popping.
    if (canPop()) {
      pop();
    } else {
      go('/');
    }
  }
}

extension GoRouterExtensions on GoRouter {
  AppStateNotifier get appState => AppStateNotifier.instance;
  void prepareAuthEvent([bool ignoreRedirect = false]) =>
      appState.hasRedirect() && !ignoreRedirect
          ? null
          : appState.updateNotifyOnAuthChange(false);
  bool shouldRedirect(bool ignoreRedirect) =>
      !ignoreRedirect && appState.hasRedirect();
  void clearRedirectLocation() => appState.clearRedirectLocation();
  void setRedirectLocationIfUnset(String location) =>
      appState.updateNotifyOnAuthChange(false);
}

extension _GoRouterStateExtensions on GoRouterState {
  Map<String, dynamic> get extraMap =>
      extra != null ? extra as Map<String, dynamic> : {};
  Map<String, dynamic> get allParams => <String, dynamic>{}
    ..addAll(pathParameters)
    ..addAll(uri.queryParameters)
    ..addAll(extraMap);
  TransitionInfo get transitionInfo => extraMap.containsKey(kTransitionInfoKey)
      ? extraMap[kTransitionInfoKey] as TransitionInfo
      : TransitionInfo.appDefault();
}

class FFParameters {
  FFParameters(this.state, [this.asyncParams = const {}]);

  final GoRouterState state;
  final Map<String, Future<dynamic> Function(String)> asyncParams;

  Map<String, dynamic> futureParamValues = {};

  // Parameters are empty if the params map is empty or if the only parameter
  // present is the special extra parameter reserved for the transition info.
  bool get isEmpty =>
      state.allParams.isEmpty ||
      (state.allParams.length == 1 &&
          state.extraMap.containsKey(kTransitionInfoKey));
  bool isAsyncParam(MapEntry<String, dynamic> param) =>
      asyncParams.containsKey(param.key) && param.value is String;
  bool get hasFutures => state.allParams.entries.any(isAsyncParam);
  Future<bool> completeFutures() => Future.wait(
        state.allParams.entries.where(isAsyncParam).map(
          (param) async {
            final doc = await asyncParams[param.key]!(param.value)
                .onError((_, __) => null);
            if (doc != null) {
              futureParamValues[param.key] = doc;
              return true;
            }
            return false;
          },
        ),
      ).onError((_, __) => [false]).then((v) => v.every((e) => e));

  dynamic getParam<T>(
    String paramName,
    ParamType type, {
    bool isList = false,
    StructBuilder<T>? structBuilder,
  }) {
    if (futureParamValues.containsKey(paramName)) {
      return futureParamValues[paramName];
    }
    if (!state.allParams.containsKey(paramName)) {
      return null;
    }
    final param = state.allParams[paramName];
    // Got parameter from `extras`, so just directly return it.
    if (param is! String) {
      return param;
    }
    // Return serialized value.
    return deserializeParam<T>(
      param,
      type,
      isList,
      structBuilder: structBuilder,
    );
  }
}

class FFRoute {
  const FFRoute({
    required this.name,
    required this.path,
    required this.builder,
    this.requireAuth = false,
    this.asyncParams = const {},
    this.routes = const [],
  });

  final String name;
  final String path;
  final bool requireAuth;
  final Map<String, Future<dynamic> Function(String)> asyncParams;
  final Widget Function(BuildContext, FFParameters) builder;
  final List<GoRoute> routes;

  GoRoute toRoute(AppStateNotifier appStateNotifier) => GoRoute(
        name: name,
        path: path,
        redirect: (context, state) {
          if (appStateNotifier.shouldRedirect) {
            final redirectLocation = appStateNotifier.getRedirectLocation();
            appStateNotifier.clearRedirectLocation();
            return redirectLocation;
          }

          if (requireAuth && !appStateNotifier.loggedIn) {
            appStateNotifier.setRedirectLocationIfUnset(state.uri.toString());
            return '/login';
          }

          // Trava por nível de acesso (RBAC). Só bloqueia quando o papel já é
          // conhecido — o menu seta AccessControl.current após carregar o
          // usuário. No cold-start (none) deixa passar: a Home é comum a todos
          // e o gate de menu + RLS cobrem enquanto o papel não resolveu.
          final role = AccessControl.current;
          if (appStateNotifier.loggedIn &&
              role != PanelRole.none &&
              !AccessControl.canView(role, name)) {
            return HomePageWidget.routePath;
          }
          return null;
        },
        pageBuilder: (context, state) {
          fixStatusBarOniOS16AndBelow(context);
          final ffParams = FFParameters(state, asyncParams);
          final page = ffParams.hasFutures
              ? FutureBuilder(
                  future: ffParams.completeFutures(),
                  builder: (context, _) => builder(context, ffParams),
                )
              : builder(context, ffParams);
          final child = appStateNotifier.loading
              ? isWeb
                  ? Container()
                  : Container(
                      color: FlutterFlowTheme.of(context).primaryText,
                      child: Center(
                        child: const AppAssetImage(
                          'assets/images/Logo_AEROTG_NEGATIVO_V.png',
                          width: 200.0,
                          height: 200.0,
                          fit: BoxFit.contain,
                        ),
                      ),
                    )
              : page;

          final transitionInfo = state.transitionInfo;
          return transitionInfo.hasTransition
              ? CustomTransitionPage(
                  key: state.pageKey,
                  name: state.name,
                  child: child,
                  transitionDuration: transitionInfo.duration,
                  transitionsBuilder:
                      (context, animation, secondaryAnimation, child) =>
                          PageTransition(
                    type: transitionInfo.transitionType,
                    duration: transitionInfo.duration,
                    reverseDuration: transitionInfo.duration,
                    alignment: transitionInfo.alignment,
                    child: child,
                  ).buildTransitions(
                    context,
                    animation,
                    secondaryAnimation,
                    child,
                  ),
                )
              : MaterialPage(
                  key: state.pageKey, name: state.name, child: child);
        },
        routes: routes,
      );
}

class TransitionInfo {
  const TransitionInfo({
    required this.hasTransition,
    this.transitionType = PageTransitionType.fade,
    this.duration = const Duration(milliseconds: 300),
    this.alignment,
  });

  final bool hasTransition;
  final PageTransitionType transitionType;
  final Duration duration;
  final Alignment? alignment;

  static TransitionInfo appDefault() => TransitionInfo(hasTransition: false);
}

class RootPageContext {
  const RootPageContext(this.isRootPage, [this.errorRoute]);
  final bool isRootPage;
  final String? errorRoute;

  static bool isInactiveRootPage(BuildContext context) {
    final rootPageContext = context.read<RootPageContext?>();
    final isRootPage = rootPageContext?.isRootPage ?? false;
    final location = GoRouterState.of(context).uri.toString();
    return isRootPage &&
        location != '/' &&
        location != rootPageContext?.errorRoute;
  }

  static Widget wrap(Widget child, {String? errorRoute}) => Provider.value(
        value: RootPageContext(true, errorRoute),
        child: child,
      );
}

extension GoRouterLocationExtension on GoRouter {
  String getCurrentLocation() {
    final RouteMatch lastMatch = routerDelegate.currentConfiguration.last;
    final RouteMatchList matchList = lastMatch is ImperativeRouteMatch
        ? lastMatch.matches
        : routerDelegate.currentConfiguration;
    return matchList.uri.toString();
  }
}

/// HARDENING MANUAL — não regerar.
/// Mesma fonte da verdade usada pelo `redirect:` global. Sem isso, o
/// builder do _initialize escolheria o alvo baseado só no
/// `appStateNotifier`, que pode estar desatualizado no cold-start.
String _resolveTarget(AppStateNotifier appStateNotifier) {
  final loggedIn = appStateNotifier.loggedIn ||
      SupaFlow.client.auth.currentUser != null;
  return loggedIn ? HomePageWidget.routePath : LoginWidget.routePath;
}

/// HARDENING MANUAL — não regerar.
/// Renderizado por '/' (ou erro de rota) enquanto o redirect global
/// dispara para /homePage ou /login. Evita ver HomePageWidget cru sem
/// AppShell (menu lateral) por uma fração de frame.
class _ShellRedirectScreen extends StatefulWidget {
  const _ShellRedirectScreen({required this.target});

  final String target;

  @override
  State<_ShellRedirectScreen> createState() => _ShellRedirectScreenState();
}

class _ShellRedirectScreenState extends State<_ShellRedirectScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        GoRouter.of(context).go(widget.target);
      } catch (_) {
        // Caso o router ainda não esteja pronto, ignoramos —
        // o `redirect:` global já cobre a próxima resolução.
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF313131),
      body: Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            color: Color(0xFFC2D51C),
          ),
        ),
      ),
    );
  }
}
