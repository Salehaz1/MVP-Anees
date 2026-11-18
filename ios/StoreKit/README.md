# StoreKit testing (Debug only)

`Anees.storekit` lets the app and the tests buy subscriptions without App Store
Connect: the Run action of the Anees scheme and `AneesTests` use it. It is not
part of the app target, so no build ships it.

The product ids match `plan_products` (migration 0007). The prices are test
values for the simulator only — real prices are set in App Store Connect, and
the app always shows the App Store's own `displayPrice`.

Purchases made with this file are signed by Xcode, not Apple. The backend
accepts them only with `APP_ENV=local` and stores them as `environment = xcode`.
