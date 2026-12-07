# Package index

## Dashboard

Launch the interactive Shiny dashboard.

- [`open_hub()`](https://courier.biostats.ai/reference/open_hub.md)
  [`hub()`](https://courier.biostats.ai/reference/open_hub.md) : Launch
  the courieR dashboard

## Core workflow

The CLI pipeline: discover → scan → compare → migrate. Use
[`migrate()`](https://courier.biostats.ai/reference/migrate.md) for the
one-call path or
[`ship()`](https://courier.biostats.ai/reference/ship.md) for full
control.

- [`migrate()`](https://courier.biostats.ai/reference/migrate.md) :
  Migrate packages between two R installations in one call
- [`find_routes()`](https://courier.biostats.ai/reference/find_routes.md)
  : Detect R installations on the system
- [`manifest()`](https://courier.biostats.ai/reference/manifest.md) :
  List packages installed in a library
- [`inventory()`](https://courier.biostats.ai/reference/inventory.md) :
  Compare two package libraries
- [`ship()`](https://courier.biostats.ai/reference/ship.md) : Ship
  packages between R installations

## Utilities

Lower-level helpers used internally or for advanced scripting.

- [`report_issue()`](https://courier.biostats.ai/reference/report_issue.md)
  : Report a bug or error to the courieR issue tracker
- [`wrap()`](https://courier.biostats.ai/reference/wrap.md) : Generate a
  pak specification for a package
- [`rig_available()`](https://courier.biostats.ai/reference/rig_available.md)
  : Check if rig is available
- [`rig_install()`](https://courier.biostats.ai/reference/rig_install.md)
  : Install R via rig
- [`rig_list()`](https://courier.biostats.ai/reference/rig_list.md) :
  List rig installations

## Internal

Not intended for direct use.

- [`courieR`](https://courier.biostats.ai/reference/courieR-package.md)
  [`courieR-package`](https://courier.biostats.ai/reference/courieR-package.md)
  : courieR: Migrate Installed R Packages Between R Versions
- [`dispatch()`](https://courier.biostats.ai/reference/dispatch.md) :
  Run an R command in the background and log output
- [`inspect_shipment()`](https://courier.biostats.ai/reference/inspect_shipment.md)
  : Detect project characteristics
- [`open_depot()`](https://courier.biostats.ai/reference/open_depot.md)
  : Ensure the courier depot directory structure exists
- [`parse_dispatch_log()`](https://courier.biostats.ai/reference/parse_dispatch_log.md)
  : Parse test log
- [`parse_inspection_log()`](https://courier.biostats.ai/reference/parse_inspection_log.md)
  : Parse R CMD check log
- [`rate_shipment()`](https://courier.biostats.ai/reference/rate_shipment.md)
  : Classify shipment risk based on check and test results
- [`take_inventory()`](https://courier.biostats.ai/reference/take_inventory.md)
  : Scan project dependencies
