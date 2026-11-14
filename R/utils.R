## Utilidades compartidas por los scripts del pipeline.
suppressPackageStartupMessages({
    library(yaml)
})

## ¿La ruta es absoluta? Cubre Linux/macOS ("/..."), Windows ("C:\\" o
## "C:/") y rutas de red UNC ("\\\\servidor\\recurso").
is_absolute_path <- function(path) {
    if (!length(path)) return(logical(0))
    path <- path.expand(path)
    starts_slash <- substr(path, 1L, 1L) %in% c("/", "\\")
    starts_drive <- grepl("^[A-Za-z]:[/\\\\]", path)
    starts_slash | starts_drive
}

## Backend de paralelización portable.
## MulticoreParam solo existe en Linux/macOS; en Windows hay que usar SnowParam
## (procesos separados) o SerialParam.
make_bpparam <- function(cfg = NULL) {
    backend <- cfg$parallel$backend
    if (is.null(backend) || !nzchar(backend)) backend <- "auto"
    backend <- tolower(backend)

    workers <- cfg$parallel$workers
    if (is.null(workers) || length(workers) == 0 || is.na(workers)) {
        workers <- max(1L, parallel::detectCores() - 1L)
        ## En Windows cada worker es un proceso R completo: no conviene abusar.
        if (.Platform$OS.type == "windows") workers <- min(workers, 4L)
    }
    workers <- max(1L, as.integer(workers))

    if (identical(backend, "auto"))
        backend <- if (.Platform$OS.type == "windows") "snow" else "multicore"
    if (workers == 1L) backend <- "serial"

    switch(backend,
        serial = BiocParallel::SerialParam(progressbar = TRUE),
        multicore = BiocParallel::MulticoreParam(workers = workers,
                                                 progressbar = TRUE),
        snow = BiocParallel::SnowParam(workers = workers, type = "SOCK",
                                       progressbar = TRUE),
        stop("parallel.backend debe ser auto, multicore, snow o serial (valor: '",
             cfg$parallel$backend, "')", call. = FALSE)
    )
}

## Lee la configuración y la devuelve como lista.
read_config <- function(path = "config/config.yml") {
    if (!file.exists(path))
        stop("No existe el archivo de configuración: ", path, call. = FALSE)
    cfg <- yaml::read_yaml(path)

    ## valores null de YAML -> NULL real
    cfg$rt$min <- if (is.null(cfg$rt$min)) NA_real_ else as.numeric(cfg$rt$min)
    cfg$rt$max <- if (is.null(cfg$rt$max)) NA_real_ else as.numeric(cfg$rt$max)

    outdir <- cfg$output$dir
    dir.create(file.path(outdir, "plots"), recursive = TRUE, showWarnings = FALSE)
    cfg
}

## Un enlace simbólico roto (o el "symlink" de texto que deja git en Windows
## cuando no puede crearlos) no es un archivo de datos válido.
is_usable_file <- function(files) {
    if (!length(files)) return(logical(0))
    info <- file.info(files)
    ok <- !is.na(info$size) & info$size >= 1024
    ok[is.na(ok)] <- FALSE
    ok
}

## Lista los archivos de entrada y construye la tabla de muestras.
## Si no hay metadata.csv, deduce el grupo del nombre de archivo/carpeta.
build_sample_table <- function(cfg) {
    ## La metadata explícita manda sobre la heurística de nombres.
    if (!is.null(cfg$input$metadata) && nzchar(cfg$input$metadata)) {
        pd <- read.csv(cfg$input$metadata, stringsAsFactors = FALSE)
        if (!all(c("file", "sample_name", "sample_group") %in% names(pd)))
            stop("La metadata debe tener las columnas: file, sample_name, sample_group",
                 call. = FALSE)
        ## Rutas relativas -> relativas a input.directory. Se aceptan rutas
        ## absolutas de Linux/macOS y de Windows (C:/..., C:\\..., UNC).
        pd$file <- ifelse(is_absolute_path(pd$file), pd$file,
                          file.path(cfg$input$directory, pd$file))
        missing <- pd$file[!is_usable_file(pd$file)]
        if (length(missing))
            stop("No existen (o están vacíos/rotos) estos archivos de la metadata:\n  ",
                 paste(missing, collapse = "\n  "), call. = FALSE)
        return(pd)
    }

    files <- list.files(cfg$input$directory, pattern = cfg$input$pattern,
                        full.names = TRUE, recursive = TRUE)

    usable <- is_usable_file(files)
    if (any(!usable))
        warning("Se ignoran ", sum(!usable), " archivo(s) vacíos, enlaces ",
                "simbólicos rotos o marcadores de git en '",
                cfg$input$directory, "'.", call. = FALSE)
    files <- files[usable]

    ## Los datos de ejemplo del repo son enlaces a faahKO; en Windows git no
    ## los reproduce. Si no queda nada, se usan los del paquete instalado.
    if (!length(files)) {
        pkg <- cfg$input$fallback_package
        if (!is.null(pkg) && nzchar(pkg) && requireNamespace(pkg, quietly = TRUE)) {
            pkg_dir <- system.file("cdf", package = pkg)
            if (nzchar(pkg_dir)) {
                files <- list.files(pkg_dir, pattern = cfg$input$pattern,
                                    full.names = TRUE, recursive = TRUE)
                files <- files[is_usable_file(files)]
                if (length(files))
                    message("No hay archivos utilizables en '",
                            cfg$input$directory, "'; se usan los datos de ",
                            "ejemplo del paquete '", pkg, "'.")
            }
        }
    }

    if (!length(files))
        stop("No se encontraron archivos utilizables en '",
             cfg$input$directory, "' con el patrón '", cfg$input$pattern,
             "' (revisa rutas, patrón y enlaces simbólicos).", call. = FALSE)

    ## Heurística: el nombre de la carpeta padre es el grupo; si no, "sample".
    group <- basename(dirname(files))
    group[group %in% c(".", cfg$input$directory)] <- "sample"

    data.frame(
        file         = files,
        sample_name  = tools::file_path_sans_ext(basename(files)),
        sample_group = group,
        sample_type  = "study",
        stringsAsFactors = FALSE
    )
}

## Imprime un encabezado de paso.
step <- function(n, txt) {
    cat(sprintf("\n[%s] %s\n", n, txt))
    utils::flush.console()
}

## Guarda un gráfico base-R en PNG.
save_png <- function(expr, file, width = 1600, height = 1200, res = 150) {
    grDevices::png(file, width = width, height = height, res = res)
    on.exit(grDevices::dev.off())
    force(expr)
}
