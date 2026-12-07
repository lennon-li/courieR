project_risk_ui <- function(id) {
  uiOutput(NS(id, "panel"))
}

project_risk_server <- function(id, project_path) {
  if (is.null(project_path)) return(invisible(NULL))

  moduleServer(id, function(input, output, session) {
    ns <- session$ns
    local_inventory <- reactive(courieR::take_inventory(project_path))
    scan_result <- reactiveVal(NULL)

    output$panel <- renderUI({
      bslib::card(
        bslib::card_header("Project dependencies"),
        bslib::card_body(
          tags$p(as.character(project_path)),
          checkboxInput(
            ns("consent"),
            "Send public CRAN package names and exact versions to Sonatype Guide"
          ),
          actionButton(ns("scan"), "Scan dependency risk"),
          textOutput(ns("scan_note")),
          DT::DTOutput(ns("dependencies"))
        )
      )
    })

    observeEvent(input$scan, {
      if (!isTRUE(input$consent)) {
        showNotification("Confirm sharing of public CRAN coordinates to start the scan.",
                         type = "warning")
        return()
      }
      result <- withProgress(message = "Checking project dependencies with Sonatype Guide", {
        tryCatch(courieR::take_inventory(project_path, scan_risk = TRUE),
                 error = function(e) NULL)
      })
      if (is.null(result)) {
        scan_result(NULL)
        showNotification("The risk scan could not read the project inventory.", type = "error")
        return()
      }
      scan_result(result)
    })

    output$scan_note <- renderText({
      result <- scan_result()
      if (is.null(result)) {
        return("The scan requires curl and a Sonatype Guide personal access token (GUIDE_PAT).")
      }
      if (nrow(result) == 0L) return("No dependencies found in DESCRIPTION or renv.lock.")
      "Flags mark scores of 7 or higher. An empty advisory result can mean the version was unmatched."
    })

    output$dependencies <- DT::renderDT({
      result <- scan_result()
      if (is.null(result)) result <- local_inventory()
      labels <- c(
        package = "Package", source = "Declared in", constraint = "Constraint",
        installed_version = "Installed version", lockfile_version = "Locked version",
        scan_version = "Scan version", scan_version_source = "Version source",
        scan_status = "Lookup outcome", scan_detail = "Details", advisory_count = "Advisories",
        max_cvss = "Highest CVSS", severity = "Severity", flagged = "Flagged"
      )
      columns <- intersect(names(labels), names(result))
      view <- as.data.frame(result)[columns]
      names(view) <- unname(labels[columns])
      if ("scan_status" %in% columns) {
        outcomes <- c(unavailable = "Unavailable", failed = "Failed", unknown = "Unknown or skipped",
                      advisories_found = "Advisories found",
                      no_advisories_returned = "No advisories returned")
        view[["Lookup outcome"]] <- unname(outcomes[result$scan_status])
      }
      DT::datatable(view, rownames = FALSE, options = list(scrollX = TRUE, pageLength = 10))
    })
  })
}
