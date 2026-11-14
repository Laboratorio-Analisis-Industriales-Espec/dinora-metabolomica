#!/usr/bin/env Rscript
## ---------------------------------------------------------------------------
## Instala los paquetes del pipeline con el R del sistema.
##
## Es la vía para Windows (y la alternativa sin conda en Linux/macOS): bioconda
## NO publica binarios de xcms ni mzR para win-64, así que allí no se puede usar
## env/environment.yml con micromamba.
##
## Uso:
##   Rscript env/install_packages.R                 # Bioconductor acorde al R
##   Rscript env/install_packages.R 3.20            # fija Bioconductor 3.20
##   Rscript env/install_packages.R --force         # reinstala todo
##
## Requisitos en Windows: R >= 4.4 y Rtools (xcms y mzR se compilan desde
## fuente). https://cran.r-project.org/bin/windows/Rtools/
## ---------------------------------------------------------------------------
args <- commandArgs(trailingOnly = TRUE)

force <- "--force" %in% args
args  <- setdiff(args, "--force")
bioc_version <- if (length(args) && nzchar(args[1]) && args[1] != "auto") {
    args[1]
} else {
    NULL   # BiocManager elige la versión de Bioconductor acorde al R instalado
}

ncpus <- max(1L, parallel::detectCores() - 1L)

cat(">> R:", R.version.string, "\n")
cat(">> Plataforma:", R.version$platform, "\n")
cat(">> Procesos de compilación/instalación:", ncpus, "\n\n")

if (getRversion() < "4.4.0") {
    warning("El pipeline se validó con R >= 4.4 (detectado ", getRversion(),
            "). xcms podría no estar disponible para esta versión.",
            call. = FALSE)
}

if (.Platform$OS.type == "windows" && !nzchar(Sys.which("make"))) {
    message("NOTA: no encuentro 'make' (Rtools). Si Bioconductor/CRAN tienen ",
            "binario para Windows no hará falta;\n",
            "      si algún paquete debe compilarse desde fuente, la ",
            "instalación fallará. Rtools:\n",
            "      https://cran.r-project.org/bin/windows/Rtools/\n")
}

options(repos = c(CRAN = "https://cloud.r-project.org"))

cran_pkgs <- c("BiocManager", "yaml", "pheatmap", "ggplot2", "rmarkdown")
bioc_pkgs <- c("xcms", "MetaboAnnotation", "CompoundDb", "MsBackendMgf",
               "MsDataHub", "faahKO")

is_installed <- function(pkg) {
    isTRUE(requireNamespace(pkg, quietly = TRUE))
}

install_missing <- function(pkgs, installer) {
    todo <- if (force) pkgs else pkgs[!vapply(pkgs, is_installed, logical(1))]
    if (!length(todo)) {
        cat(">> Ya instalados:", paste(pkgs, collapse = ", "), "\n")
        return(invisible(NULL))
    }
    cat(">> Instalando:", paste(todo, collapse = ", "), "\n")
    installer(todo)
}

## 1) CRAN (incluye BiocManager)
install_missing(cran_pkgs, function(pkgs) {
    utils::install.packages(pkgs, Ncpus = ncpus, dependencies = TRUE)
})

if (!is_installed("BiocManager"))
    stop("No se pudo instalar BiocManager. Revisa la conexión a CRAN.",
         call. = FALSE)

## 2) Bioconductor (opcionalmente con versión fija)
if (!is.null(bioc_version)) {
    cat(">> Fijando Bioconductor", bioc_version, "\n")
    tryCatch(
        BiocManager::install(version = bioc_version, ask = FALSE,
                             update = FALSE),
        error = function(e)
            stop("No se pudo fijar Bioconductor ", bioc_version, ": ",
                 conditionMessage(e), "\n  ¿Es compatible con R ",
                 getRversion(), "?", call. = FALSE)
    )
}

install_missing(bioc_pkgs, function(pkgs) {
    BiocManager::install(pkgs, ask = FALSE, update = FALSE, Ncpus = ncpus)
})

## 3) Verificación
all_pkgs <- c(cran_pkgs, bioc_pkgs)
ok <- vapply(all_pkgs, is_installed, logical(1))
print(data.frame(paquete = all_pkgs, instalado = ok), row.names = FALSE)

if (!all(ok))
    stop("Faltan paquetes: ", paste(all_pkgs[!ok], collapse = ", "),
         "\n  Revisa el log de instalación (en Windows, casi siempre falta Rtools).",
         call. = FALSE)

cat("\n>> Versiones clave:\n")
for (p in c("xcms", "MetaboAnnotation", "CompoundDb", "Spectra", "MsExperiment")) {
    cat(sprintf("   %-16s %s\n", p, as.character(utils::packageVersion(p))))
}
cat("\n>> Listo. Siguiente paso:  run.bat  (Windows)  o  ./run.sh  (Linux/macOS)\n")
