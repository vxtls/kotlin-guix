"""Publish the source-built Zinc distribution in Gradle's Maven layout."""

import sys
from pathlib import Path
from shutil import copyfile
from xml.etree import ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


def publish(repository, coordinate, source=None, dependencies=(), classifier=None):
    group, artifact, version = coordinate
    directory = repository.joinpath(*group.split("."), artifact, version)
    directory.mkdir(parents=True, exist_ok=True)
    jar = directory / f"{artifact}-{version}.jar"
    if source is not None:
        filename = f"{artifact}-{version}-{classifier}.jar" if classifier else jar.name
        copyfile(source, directory / filename)

    project = ET.Element("project", xmlns="http://maven.apache.org/POM/4.0.0")
    for tag, value in zip(("modelVersion", "groupId", "artifactId", "version"),
                          ("4.0.0", *coordinate)):
        ET.SubElement(project, tag).text = value
    if dependencies:
        parent = ET.SubElement(project, "dependencies")
        for dependency in dependencies:
            node = ET.SubElement(parent, "dependency")
            tags = ("groupId", "artifactId", "version", "classifier", "optional")
            for tag, value in zip(tags, dependency):
                if value is not None:
                    ET.SubElement(node, tag).text = value
    ET.indent(project)
    ET.ElementTree(project).write(jar.with_suffix(".pom"), encoding="utf-8",
                                  xml_declaration=True)
    return jar


def build_incremental_compiler(libraries, output):
    # The historical Maven artifact contains these split sbt libraries.
    modules = (
        "api", "classfile", "classpath", "compile", "compiler-integration",
        "control", "incremental-compiler", "io", "jline", "launcher-interface",
        "logging", "persist", "process", "relation", "sbinary_2.10",
    )
    entries = {}
    for module in modules:
        with ZipFile(libraries / f"{module}.jar") as archive:
            for entry in archive.infolist():
                if entry.is_dir() or entry.filename in (
                    "META-INF/MANIFEST.MF", "META-INF/INDEX.LIST"
                ):
                    continue
                name = entry.filename
                if Path(name).name.startswith(("LICENSE", "NOTICE")):
                    name = f"{name}_{module}"
                data = archive.read(entry)
                if entries.setdefault(name, data) != data:
                    raise ValueError(f"Conflicting JAR entry {name} from {module}")
    with ZipFile(output, "w") as archive:
        for name, data in sorted(entries.items()):
            archive.writestr(ZipInfo(name), data, compress_type=ZIP_DEFLATED)


def main(libraries, repository):
    scala_library = ("org.scala-lang", "scala-library", "2.10.6")
    scala_reflect = ("org.scala-lang", "scala-reflect", "2.10.6")
    scala_compiler = ("org.scala-lang", "scala-compiler", "2.10.6")
    interface = ("com.typesafe.sbt", "sbt-interface", "0.13.15")
    bridge = ("com.typesafe.sbt", "compiler-interface", "0.13.15")
    incremental = ("com.typesafe.sbt", "incremental-compiler", "0.13.15")
    nailgun = ("com.martiansoftware", "nailgun-server", "0.9.1")

    publish(repository, scala_library, libraries / "scala-library.jar")
    publish(repository, scala_reflect, libraries / "scala-reflect.jar", (scala_library,))
    publish(repository, scala_compiler, libraries / "scala-compiler.jar",
            (scala_library, scala_reflect))
    publish(repository, interface, libraries / "sbt-interface.jar", (scala_library,))
    publish(repository, bridge, libraries / "compiler-interface-sources.jar",
            (scala_library,), classifier="sources")
    publish(repository, nailgun, libraries / "nailgun-server.jar")
    aggregate = publish(repository, incremental,
                        dependencies=(scala_compiler, scala_library, interface))
    build_incremental_compiler(libraries, aggregate)
    publish(repository, ("com.typesafe.zinc", "zinc", "0.3.15"),
            libraries / "zinc-0.3.15.jar",
            (scala_library, incremental, (*bridge, "sources"),
             (*nailgun, None, "true")))


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
