;; Source-built SDK components from the IntelliJ Community 172 source archive.

(define (intellij-172-module name jar modules inputs)
  (package
    (name name)
    (version "172")
    (source (intellij-module-by-branch modules version
              "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n" '()))
    (build-system ant-build-system)
    (native-inputs inputs)
    (arguments
     `(#:jdk ,icedtea-8
       #:source-dir "module/src"
       #:jar-name ,jar
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")
       #:phases
       (modify-phases %standard-phases
         (add-before 'build 'copy-resources
           (lambda _
             (for-each
              (lambda (file)
                (let ((target (string-append "build/classes/"
                                             (substring file 11))))
                  (mkdir-p (dirname target))
                  (copy-file file target)))
              (find-files "module/src"
                          (lambda (file stat)
                            (not (string-suffix? ".java" file))))))))))
    (home-page "https://github.com/JetBrains/intellij-community/tree/172")
    (synopsis "IntelliJ Platform SDK module")
    (description "A runtime module from the IntelliJ Community 172 source tree.")
    (license license:asl2.0)))

(define intellij-boot-172
  (intellij-172-module "intellij-boot" "boot.jar" '("platform/boot") '()))

(define intellij-external-system-rt-172
  (intellij-172-module "intellij-external-system-rt" "external-system-rt.jar"
                       '("platform/external-system-rt")
                       (list intellij-annotations-172)))

(define intellij-forms-rt-172
  (intellij-172-module "intellij-forms-rt" "forms_rt.jar"
                       '("platform/forms_rt") '()))

(define intellij-idea-rt-172
  (intellij-172-module "intellij-idea-rt" "idea_rt.jar"
                       '("java/java-runtime") (list ant java-junit)))

(define intellij-jps-launcher-172
  (intellij-172-module "intellij-jps-launcher" "jps-launcher.jar"
                       '("jps/jps-launcher") '()))

(define intellij-ant-layout-172
  (intellij-172-module "intellij-ant-layout" "antlayout.jar"
                       '("jps/antLayout") (list ant)))

(define intellij-java-decompiler-engine-172
  (intellij-172-module "intellij-java-decompiler-engine"
                       "java-decompiler-engine.jar"
                       '("plugins/java-decompiler/engine") '()))

(define intellij-openjfx-8u202-source
  ;; This archive mirrors the original Mercurial 8u202-ga release.
  (origin
    (method url-fetch)
    (uri "https://github.com/danwood76/openjfx8-mirror/releases/download/8u202-ga/8u202-ga.tar.bz2")
    (file-name "openjfx-8u202-ga.tar.bz2")
    (sha256
     (base32 "1zysf690n39i4fimfp779f2iwxskwfwj11whwz55m6v6wyxxcgl1"))))

(define (intellij-openjfx-module module source-dirs dependencies)
  (let ((jar (string-append "java-openjfx-" module ".jar"))
        (resources (string-append "modules/" module "/src/main/resources")))
    (package
      (inherit java-openjfx-build)
      (name (string-append "java-openjfx-" module))
      (source intellij-openjfx-8u202-source)
      (arguments
       `(#:jdk ,icedtea-8
         #:tests? #f
         #:phases
         (modify-phases %standard-phases
           (replace 'build
             (lambda _
               (mkdir-p "build/classes")
               (apply invoke "javac" "-source" "8" "-target" "8"
                      "-XDignore.symbol.file" "-encoding" "UTF-8"
                      "-cp" (getenv "CLASSPATH") "-d" "build/classes"
                      (apply append (map (lambda (directory)
                                           (find-files directory "\\.java$"))
                                         ',source-dirs)))
               (when (file-exists? ,resources)
                 (copy-recursively ,resources "build/classes"))
               (mkdir-p "build/jar")
               (invoke "jar" "cf" (string-append "build/jar/" ,jar)
                       "-C" "build/classes" ".")))
           (replace 'install (install-jars "build/jar")))))
      (native-inputs '())
      (propagated-inputs dependencies)
      (synopsis (string-append "OpenJFX 8 " module " Java module"))
      (description "This package supplies the Java classes and resources of an
OpenJFX 8 module for the Scene Builder Kit build."))))

(define intellij-openjfx-fxml-8.202
  (package
    (inherit java-openjfx-build)
    (name "java-openjfx-fxml")
    (source intellij-openjfx-8u202-source)
    (arguments
     `(#:jdk ,icedtea-8
       #:jar-name "java-openjfx-fxml.jar"
       #:source-dir "modules/fxml/src/main/java"
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")))
    (native-inputs '())
    (propagated-inputs (list java-openjfx-base java-openjfx-graphics))
    (synopsis "FXML support for OpenJFX 8")
    (description "FXML loads and binds XML descriptions of JavaFX user interfaces.")))

(define intellij-openjfx-swing-8.202
  (let ((module
         (intellij-openjfx-module "swing" '("modules/swing/src/main/java")
                                  (list java-openjfx-base java-openjfx-graphics))))
    (package
      (inherit module)
      (arguments
       (substitute-keyword-arguments (package-arguments module)
         ((#:phases phases)
          `(modify-phases ,phases
             (add-before 'build 'adapt-icedtea-surface-scale
               (lambda _
                 ;; IcedTea provides a double-valued horizontal device scale.
                 (substitute* "modules/swing/src/main/java/javafx/embed/swing/JFXPanel.java"
                   (("\\(\\(SunGraphics2D\\)g\\)\\.surfaceData\\.getDefaultScale\\(\\)")
                    "(int) Math.round(((SunGraphics2D)g).surfaceData.getDefaultScaleX())")))))))))))

(define intellij-openjfx-media-8.202
  (package
    (inherit java-openjfx-media)
    (source intellij-openjfx-8u202-source)))

(define intellij-openjfx-web-8.202
  (intellij-openjfx-module
   "web" '("modules/web/src/main/java"
           "modules/web/src/main/native/Source/WebCore/bindings/java/dom3/java")
   (list java-openjfx-base java-openjfx-graphics java-openjfx-controls
         intellij-openjfx-media-8.202)))

(define intellij-scene-builder-kit-8.2.0
  (package
    (name "intellij-scene-builder-kit")
    (version "8.2.0")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://codeload.github.com/gluonhq/scenebuilder/tar.gz/"
             "5e0f67d83e4066e4a67ff890484cbfc2fe1d22fe"))
       (file-name (string-append "scenebuilder-" version ".tar.gz"))
       (sha256
        (base32 "03nc9fiq0wv3bv5adi360vm0rpwqykx7495kcwgfcjsap2chghvk"))))
    (build-system ant-build-system)
    (propagated-inputs
     (list intellij-openjfx-fxml-8.202 intellij-openjfx-swing-8.202
           intellij-openjfx-web-8.202 java-openjfx-controls
           maven-resolver-api maven-resolver-spi maven-resolver-impl
           maven-resolver-util maven-resolver-provider
           maven-resolver-connector-basic maven-resolver-transport-file
           maven-resolver-transport-http java-httpcomponents-httpclient
           java-commons-codec java-commons-lang3 java-plexus-utils java-jsonp-impl))
    (arguments
     `(#:jdk ,icedtea-8
       #:jar-name ,(string-append "SceneBuilderKit-" version ".jar")
       #:source-dir "src/main/java"
       #:tests? #f                ; The Kit tests start a JavaFX GUI.
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")
       #:phases
       (modify-phases %standard-phases
         (add-before 'build 'copy-resources
           (lambda _
             (copy-recursively
              "src/main/resources/com/oracle/javafx/scenebuilder"
              "build/classes/com/oracle/javafx/scenebuilder")
             (mkdir-p "build/classes/META-INF")
             (copy-file "src/main/resources/LICENSE"
                        "build/classes/META-INF/LICENSE")))
         (replace 'build
           (lambda* (#:key make-flags #:allow-other-keys)
             (apply invoke "ant" "compile" make-flags)
             (mkdir-p "build/jar")
             ;; kitJar contains only the Kit namespace. Library Manager also
             ;; refers to classes from the application namespace at runtime.
             (let ((namespace "com/oracle/javafx/scenebuilder/"))
               (invoke "jar" "cf"
                       ,(string-append "build/jar/SceneBuilderKit-" version ".jar")
                       "-C" "build/classes" (string-append namespace "kit")
                       "-C" "build/classes" "META-INF/LICENSE")
               (invoke "jar" "cf"
                       ,(string-append "build/jar/SceneBuilderKit-app-support-" version ".jar")
                       "-C" "build/classes" (string-append namespace "app"))))))))
    (home-page "https://github.com/gluonhq/scenebuilder")
    (synopsis "Embeddable JavaFX Scene Builder 8 Kit")
    (description "The Scene Builder Kit provides the FXML editor, scene
hierarchy, component library, and property inspector used by IntelliJ's
JavaFX integration.")
    (license license:bsd-3)))

;; The original, patched third-party sources are included in lib/src of the
;; same fixed-output IntelliJ source archive. Preserve that source provenance.
(define* (intellij-172-library-source archive #:optional resource-jar)
  (origin
    (inherit (package-source intellij-community-172-source))
    (modules '((guix build utils) (ice-9 ftw)))
    (snippet
     `(begin
        (rename-file ,(string-append "lib/src/" archive) "source.zip")
        ,@(if resource-jar
              `((rename-file ,(string-append "lib/" resource-jar) "resources.jar"))
              '())
        (for-each delete-file-recursively
                  (scandir "." (lambda (name)
                                  (not (member name '("." ".." "source.zip"
                                                      "resources.jar"))))))))))

(define intellij-commons-httpclient-3.1
  (package
    (inherit java-commons-httpclient)
    (name "intellij-commons-httpclient")
    (source (intellij-172-library-source "commons-httpclient-3.1-src-patched.zip"))
    (native-inputs (modify-inputs (package-native-inputs java-commons-httpclient)
                     (append unzip)))
    (arguments
     (substitute-keyword-arguments (package-arguments java-commons-httpclient)
       ((#:jdk _ #f) icedtea-8)
       ((#:phases phases)
        `(modify-phases ,phases
           (add-after 'unpack 'unpack-patched-httpclient
             (lambda _
               (invoke "unzip" "-q" "source.zip")
               (chdir "commons-httpclient-3.1")
               (for-each delete-file (find-files "." "\\.(jar|class)$"))))))))
    (synopsis "Commons HttpClient 3.1 with IntelliJ's patches")))

(define (intellij-172-java-library name version jar archive source-dir
                                   dependencies license resource-jar)
  (package
    (name name)
    (version version)
    (source (intellij-172-library-source archive resource-jar))
    (build-system ant-build-system)
    (native-inputs (list unzip))
    (propagated-inputs dependencies)
    (arguments
     `(#:jdk ,icedtea-8
       #:source-dir ,source-dir
       #:jar-name ,jar
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")
       #:phases
       (modify-phases %standard-phases
         (add-after 'unpack 'unpack-sources
           (lambda _
             (invoke "unzip" "-q" "source.zip" "-d" "source")))
         (add-before 'build 'copy-resources
           (lambda _
             (mkdir-p "build/classes")
             ,@(if resource-jar
                   '((invoke "unzip" "-q" "resources.jar"
                             "*.properties" "*.png" "*.gif" "*.form" "*.xml"
                             "-d" "build/classes"))
                   '())
             (for-each
              (lambda (file)
                (let ((target (string-append "build/classes/"
                                             (substring file
                                                        ,(+ 1 (string-length source-dir))))))
                  (mkdir-p (dirname target))
                  (copy-file file target)))
              (find-files ,source-dir
                          (lambda (file stat)
                            (not (string-suffix? ".java" file))))))))))
    (home-page "https://github.com/JetBrains/intellij-community/tree/172")
    (synopsis "Java library used by IntelliJ Community 172")
    (description "Build the library from its source archive in the IntelliJ 172 repository.")
    (license license)))

(define intellij-gson-2.5
  (intellij-172-java-library "intellij-gson" "2.5" "gson-2.5.jar"
                            "gson-2.5-sources.jar" "source" '()
                            license:asl2.0 #f))

(define intellij-swingx-1.6.2
  (intellij-172-java-library "intellij-swingx" "1.6.2" "swingx-core-1.6.2.jar"
                            "swingx-1.6.2-src.zip" "source/java" '()
                            license:lgpl2.1+ "swingx-core-1.6.2.jar"))

(define intellij-velocity-1.7
  (intellij-172-java-library
   "intellij-velocity" "1.7" "velocity.jar"
   "velocity-1.7-src.zip" "source/java"
   (list java-commons-collections java-commons-lang java-jakarta-oro
         java-commons-logging-minimal ant java-jdom
         (@@ (sbt) java-hadoop-log4j)
         (@@ (sbt) java-avalon-logkit-2.1-sbt-test)
         (@@ (sbt) java-werken-xpath-0.9.4-sbt-test)
         (@@ (sbt) java-servlet-api-2.3-bootstrap))
   license:asl2.0 #f))

(define intellij-jdom-172
  (intellij-172-java-library "intellij-jdom" "172" "jdom.jar"
                            "jdom.zip" "source" (list java-jaxen)
                            (package-license java-jdom) #f))

(define intellij-asm-172
  (intellij-172-java-library "intellij-asm" "172" "asm-all.jar"
                            "asm-src.zip" "source" '()
                            (package-license java-asm) #f))

(define intellij-imgscalr-4.2
  (intellij-172-java-library "intellij-imgscalr" "4.2" "imgscalr-lib-4.2.jar"
                            "imgscalr-lib-4.2-sources.jar" "source" '()
                            license:asl2.0 #f))

(define intellij-ini4j-0.5.2
  (let ((library
         (intellij-172-java-library "intellij-ini4j" "0.5.2"
                                    "ini4j-0.5.2-patched.jar"
                                    "ini4j-0.5.2-patched-sources.zip" "source"
                                    '() license:asl2.0 #f)))
    (package
      (inherit library)
      (arguments
       (substitute-keyword-arguments (package-arguments library)
         ;; Java 8's Map.remove(Object,Object) conflicts with Profile.remove.
         ((#:jdk _) icedtea-7)
         ((#:make-flags _)
          '(list "-Dant.build.javac.source=1.6"
                 "-Dant.build.javac.target=1.6")))))))

(define intellij-miglayout-core-5.0
  (intellij-172-java-library "intellij-miglayout-core" "5.0"
                            "miglayout-core-5.0.jar"
                            "miglayout-core-5.0-sources.jar" "source" '()
                            license:bsd-3 #f))

(define intellij-miglayout-swing-5.0
  (intellij-172-java-library "intellij-miglayout-swing" "5.0"
                            "miglayout-swing-5.0.jar"
                            "miglayout-swing-5.0-sources.jar" "source"
                            (list intellij-miglayout-core-5.0)
                            license:bsd-3 #f))

(define intellij-sanselan-172
  (let ((library
         (intellij-172-java-library "intellij-sanselan" "0.98-SNAPSHOT"
                                    "sanselan-0.98-snapshot.jar"
                                    "sanselan-0.98-snapshot-src.jar" "source"
                                    '() license:asl2.0 #f)))
    (package
      (inherit library)
      (arguments
       (substitute-keyword-arguments (package-arguments library)
         ((#:phases phases)
          `(modify-phases ,phases
             (add-before 'build 'set-source-encoding
               (lambda _
                 (setenv "ANT_OPTS" "-Dfile.encoding=ISO-8859-1"))))))))))

(define intellij-log4j-1.2.17
  (let ((library
         (intellij-172-java-library
          "intellij-log4j" "1.2.17" "log4j.jar" "log4j.zip" "source/java"
          (list (@@ (sbt) java-mail-1.4.1-sbt-test)
                (@@ (sbt) java-geronimo-jms-1.1-sbt-test))
          license:asl2.0 #f)))
    (package
      (inherit library)
      (arguments
       (substitute-keyword-arguments (package-arguments library)
         ((#:phases phases)
          `(modify-phases ,phases
             (add-after 'copy-resources 'copy-log4j-resources
               (lambda _
                 (copy-recursively "source/resources" "build/classes"))))))))))

(define intellij-eawt-172
  (intellij-172-java-library "intellij-eawt" "172" "eawtstub.jar"
                            "eawtstub_src.zip" "source/src" '()
                            license:asl2.0 #f))

(define intellij-sdk-util-172
  (let ((module
         (intellij-172-module
          "intellij-sdk-util" "util.jar"
          '("platform/util" "platform/util-rt")
          (list intellij-annotations-172 intellij-jdom-172
                intellij-log4j-1.2.17 java-jetbrains-trove4j
                java-native-access java-native-access-platform
                java-jakarta-oro java-iq80-snappy intellij-imgscalr-4.2
                (@ (gnu packages batik) java-libbatik)
                (@ (gnu packages batik) java-xmlgraphics-commons)
                intellij-eawt-172))))
    (package
      (inherit module)
      ;; The compiler bootstrap's util package removes desktop APIs. Build
      ;; the complete util and util-rt modules for the IDEA SDK.
      (source (origin
                (inherit (package-source module))
                (patches '())))
      (arguments
       (substitute-keyword-arguments (package-arguments module)
         ((#:phases phases)
          `(modify-phases ,phases
             (add-before 'build 'use-packaged-batik
               (lambda _
                 ;; Batik 1.16 moved this class to batik-anim.
                 (substitute* "module/src/com/intellij/util/SVGLoader.java"
                   (("org\\.apache\\.batik\\.dom\\.svg\\.SAXSVGDocumentFactory")
                    "org.apache.batik.anim.dom.SAXSVGDocumentFactory"))))
             (add-after 'copy-resources 'copy-util-resources
               (lambda _
                 (copy-recursively "module/resources" "build/classes"))))))))))

;; The platform's full JPS model includes serialization services in addition
;; to the API and implementation modules used by the early Kotlin compiler.
(define intellij-jps-model-172
  (intellij-172-module
   "intellij-jps-model" "jps-model.jar"
   '("jps/model-api" "jps/model-impl" "jps/model-serialization")
   (list intellij-annotations-172 intellij-sdk-util-172 intellij-jdom-172
         java-jetbrains-trove4j)))

(define java-jctools-core-2.0.1
  (package
    (inherit
     (maven-source-jar-package
      "java-jctools-core" "org.jctools" "jctools-core" "2.0.1"
      "0spdfwrg1cl7kbjknkw8q6b50iqrskh4s0sqlpxzdgy25s0wyr98" '()))
    (home-page "https://github.com/JCTools/JCTools")
    (license license:asl2.0)))

(define java-protobuf-javanano-3.0.0-alpha-5
  (package
    (inherit
     (maven-source-jar-package
      "java-protobuf-javanano" "com.google.protobuf.nano" "protobuf-javanano"
      "3.0.0-alpha-5"
      "0yq3iggs0j2wnjmky612mmxm1vi7y3gqs8zys50bqq7kd11mb7yi" '()))
    (home-page "https://protobuf.dev/")
    (license license:bsd-3)))

;; The standalone JPS build process uses Netty's NIO transport and protobuf
;; codecs. These are sufficient to bootstrap JPS before building the complete
;; Netty library used by the IDE's web server and plugins.
(define intellij-netty-jps-4.1.10
  (let ((library
         (intellij-172-java-library
          "intellij-netty-jps" "4.1.10.Final" "netty-jps.jar"
          "netty-all-4.1.10.Final-sources.jar" "source"
          (list java-jctools-core-2.0.1 java-protobuf-api-2.5
                java-protobuf-javanano-3.0.0-alpha-5
                intellij-log4j-1.2.17 java-commons-logging-minimal
                java-log4j-api java-slf4j-api)
          license:asl2.0 #f)))
    (package
      (inherit library)
      (arguments
       (substitute-keyword-arguments (package-arguments library)
         ((#:phases phases)
          `(modify-phases ,phases
             (delete 'configure)
             (replace 'build
               (lambda* (#:key inputs #:allow-other-keys)
                 (use-modules (srfi srfi-1))
                 (let* ((classpath
                         (string-join
                          (append-map
                           (lambda (label)
                             (find-files (assoc-ref inputs label) "\\.jar$"))
                           '("java-jctools-core" "java-protobuf-api"
                             "java-protobuf-javanano"
                             "intellij-log4j" "java-commons-logging-minimal"
                             "java-log4j-api" "java-slf4j-api"))
                          ":"))
                        (core (append (find-files "source/io/netty/util" "\\.java$")
                                      (find-files "source/io/netty/buffer" "\\.java$")
                                      (find-files "source/io/netty/bootstrap" "\\.java$")
                                      (find-files "source/io/netty/channel" "\\.java$")
                                      (find-files "source/io/netty/resolver" "\\.java$")))
                        (sources
                         (append
                          (filter
                           (lambda (file)
                             (not (any (lambda (dir)
                                         (string-prefix? dir file))
                                       '("source/io/netty/channel/epoll/"
                                         "source/io/netty/channel/unix/"
                                         "source/io/netty/channel/rxtx/"
                                         "source/io/netty/channel/sctp/"
                                         "source/io/netty/channel/udt/"
                                         "source/io/netty/resolver/dns/"))))
                           core)
                          (map (lambda (name)
                                 (string-append "source/io/netty/handler/codec/protobuf/"
                                                name ".java"))
                               '("ProtobufDecoder" "ProtobufEncoder"
                                 "ProtobufVarint32FrameDecoder"
                                 "ProtobufVarint32LengthFieldPrepender")))))
                   (apply invoke "javac" "-source" "1.8" "-target" "1.8"
                          "-cp" classpath
                          "-sourcepath" "source" "-d" "build/classes" sources)
                   (mkdir-p "build/jar")
                   (invoke "jar" "cf" "build/jar/netty-jps.jar"
                           "-C" "build/classes" "."))))
             (replace 'install
               (install-jars "build/jar")))))))))

(define intellij-jgoodies-forms-172
  (intellij-172-java-library
   "intellij-jgoodies-forms" "172" "jgoodies-forms.jar"
   "jgoodies-forms-src.zip" "source" '() license:bsd-3 #f))

(define intellij-nanoxml-2.2.3
  (let ((library
         (intellij-172-java-library
          "intellij-nanoxml" "2.2.3" "nanoxml-2.2.3.jar"
          "nanoxml.zip" "source" '() license:zlib #f)))
    (package
      (inherit library)
      (arguments
       (substitute-keyword-arguments (package-arguments library)
         ((#:make-flags _)
          '(list "-Dant.build.javac.source=1.4"
                 "-Dant.build.javac.target=1.4")))))))

(define intellij-aether-dependency-resolver-172
  (intellij-172-module
   "intellij-aether-dependency-resolver" "aether-dependency-resolver.jar"
   '("aether-dependency-resolver")
   (list intellij-annotations-172 maven-resolver-provider
         maven-resolver-api maven-resolver-impl maven-resolver-spi
         maven-resolver-util maven-resolver-connector-basic
         maven-resolver-transport-file maven-resolver-transport-http
         java-slf4j-api)))

(define intellij-jps-builders-6-172
  (let ((module
         (intellij-172-module
          "intellij-jps-builders-6" "jps-builders-6.jar"
          '("jps/jps-builders-6")
          (list intellij-annotations-172 intellij-util-rt-172
                intellij-netty-jps-4.1.10 intellij-log4j-1.2.17
                java-protobuf-api-2.5 java-jetbrains-trove4j))))
    (package
      (inherit module)
      (arguments
       (substitute-keyword-arguments (package-arguments module)
         ((#:phases phases)
          `(modify-phases ,phases
             (add-after 'configure 'use-jdk-tools
               (lambda* (#:key inputs #:allow-other-keys)
                 (setenv "CLASSPATH"
                         (string-append (getenv "CLASSPATH") ":"
                                        (assoc-ref inputs "jdk") "/lib/tools.jar"))
                 ;; These two files are excluded by .idea/compiler.xml.
                 ;; The optimized file managers are built separately for
                 ;; the corresponding legacy JDKs.
                 (mkdir-p "optimized-file-manager")
                 (for-each
                  (lambda (file)
                    (rename-file (string-append "module/src/org/jetbrains/jps/javac/" file)
                                 (string-append "optimized-file-manager/" file)))
                  '("OptimizedFileManager.java" "OptimizedFileManager17.java")))))))))))

(define intellij-jps-builders-172
  (let ((module
         (intellij-172-module
          "intellij-jps-builders" "jps-builders.jar"
          '("jps/jps-builders" "jps/javac-ref-scanner-8"
            "java/compiler/forms-compiler" "java/compiler/instrumentation-util"
            "java/compiler/instrumentation-util-8" "platform/forms_rt")
          (list intellij-annotations-172 intellij-sdk-util-172
                intellij-jps-model-172 intellij-jps-builders-6-172
                intellij-netty-jps-4.1.10 intellij-asm-172 intellij-jdom-172
                intellij-log4j-1.2.17 intellij-jgoodies-forms-172
                intellij-nanoxml-2.2.3 intellij-aether-dependency-resolver-172
                intellij-idea-rt-172 java-protobuf-api-2.5
                java-jetbrains-trove4j java-xerces
                maven-resolver-api java-httpcomponents-httpclient
                java-httpcomponents-httpcore java-commons-codec
                java-commons-logging-minimal java-slf4j-api))))
    (package
      (inherit module)
      (arguments
       (substitute-keyword-arguments (package-arguments module)
         ((#:phases phases)
          `(modify-phases ,phases
             (add-after 'configure 'use-jdk-tools
               (lambda* (#:key inputs #:allow-other-keys)
                 (setenv "CLASSPATH"
                         (string-append (getenv "CLASSPATH") ":"
                                        (assoc-ref inputs "jdk") "/lib/tools.jar")))))))))))

(define intellij-ui-designer-jps-plugin-172
  (intellij-172-module
   "intellij-ui-designer-jps-plugin" "ui-designer-jps-plugin.jar"
   '("plugins/ui-designer/jps-plugin")
   (list intellij-jps-builders-172 intellij-jps-builders-6-172
         intellij-jps-model-172
         intellij-sdk-util-172 intellij-annotations-172 intellij-jdom-172
         intellij-asm-172 java-jetbrains-trove4j)))

(define (intellij-groovy-compile source-dir jar-name)
  `(lambda _
     (let ((classpath (getenv "CLASSPATH")))
       (mkdir-p "build/classes")
       (apply invoke "java" "-cp" classpath
              "org.codehaus.groovy.tools.FileSystemCompiler"
              "--jointCompilation" "-cp" classpath "-d" "build/classes"
              (find-files ,source-dir "\\.(java|groovy)$"))
       (mkdir-p "build/jar")
       (invoke "jar" "cf" (string-append "build/jar/" ,jar-name)
               "-C" "build/classes" "."))))

(define intellij-gant-1.9.11
  (package
    (name "intellij-gant")
    (version "1.9.11")
    (source (origin
              (method url-fetch)
              (uri (string-append
                    "https://repo1.maven.org/maven2/org/codehaus/gant/"
                    "gant_groovy2.3/" version
                    "/gant_groovy2.3-" version "-sources.jar"))
              (file-name (string-append "gant-" version "-sources.zip"))
              (sha256
               (base32 "0kxp4fawjijmig09n3p5zkd7257yj3ps8vdg9y26rbb89acm8jda"))))
    (build-system ant-build-system)
    (native-inputs (list unzip groovy-all-2.4.12 java-commons-cli))
    (arguments
     `(#:jdk ,icedtea-8
       #:jar-name "gant.jar"
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (add-after 'unpack 'enter-sources
           (lambda _
             ;; Ant's ZIP unpack phase enters the first directory.
             (chdir "..")))
         (replace 'build ,(intellij-groovy-compile "." "gant.jar"))
         (replace 'install (install-jars "build/jar")))))
    (home-page "https://github.com/Gant/Gant")
    (synopsis "Groovy build scripting for Ant")
    (description "Gant runs the IntelliJ Community 172 distribution build scripts.")
    (license license:asl2.0)))

(define intellij-cli-parser-1.1
  (maven-source-jar-package
   "intellij-cli-parser" "com.github.spullara.cli-parser" "cli-parser" "1.1"
   "0dm83j9b2992syzc589zn9hz8rm3q5fjz1xvirdyf72nyi98mwhb" '()))

(define intellij-jps-standalone-builder-172
  (let ((module
         (intellij-172-module
          "intellij-jps-standalone-builder" "jps-standalone-builder.jar"
          '("jps/standalone-builder")
          (list intellij-gant-1.9.11 groovy-all-2.4.12 java-commons-cli
                intellij-cli-parser-1.1
                intellij-jps-builders-172 intellij-jps-builders-6-172
                intellij-jps-model-172 intellij-sdk-util-172 intellij-jdom-172
                intellij-log4j-1.2.17 intellij-annotations-172
                java-jetbrains-trove4j java-protobuf-api-2.5))))
    (package
      (inherit module)
      (arguments
       (substitute-keyword-arguments (package-arguments module)
         ((#:phases phases)
          `(modify-phases ,phases
             (replace 'build
               ,(intellij-groovy-compile
                 "module/src" "jps-standalone-builder.jar"))
             (replace 'install (install-jars "build/jar")))))))))

(define (intellij-kotlin-jps-plugin-package source-origin version bootstrap-package)
  (package
    (name "intellij-kotlin-jps-plugin")
    (version version)
    (source source-origin)
    (build-system ant-build-system)
    (native-inputs
     `(("kotlin-bootstrap" ,bootstrap-package)
       ,@(map (lambda (package) (list (package-name package) package))
              (list intellij-jps-builders-172 intellij-jps-builders-6-172
                    intellij-jps-model-172 intellij-sdk-util-172
                    intellij-jdom-172 intellij-asm-172 intellij-annotations-172
                    java-jetbrains-trove4j java-hawtjni java-jansi-1.14))))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((lib (string-append (assoc-ref inputs "kotlin-bootstrap")
                                        "/lib/"))
                    (hawtjni-jar
                     (string-append (assoc-ref inputs "java-hawtjni")
                                    "/lib/m2/org/fusesource/hawtjni/hawtjni-runtime/"
                                    ,(package-version java-hawtjni)
                                    "/hawtjni-runtime-"
                                    ,(package-version java-hawtjni) ".jar"))
                    (jansi-jar
                     (string-append (assoc-ref inputs "java-jansi")
                                    "/lib/m2/org/fusesource/jansi/jansi/1.14/jansi-1.14.jar"))
                    (compiler-classpath
                     (string-join
                      (map (lambda (jar) (string-append lib jar))
                           '("kotlin-compiler.jar" "kotlin-stdlib.jar"
                             "kotlin-reflect.jar" "kotlin-script-runtime.jar"))
                      ":"))
                    (classpath
                     (string-join
                      (append
                       (map (lambda (entry)
                              (string-append (assoc-ref inputs (car entry))
                                             "/share/java/" (cdr entry)))
                            '(("intellij-jps-builders" . "jps-builders.jar")
                              ("intellij-jps-builders-6" . "jps-builders-6.jar")
                              ("intellij-jps-model" . "jps-model.jar")
                              ("intellij-sdk-util" . "util.jar")
                              ("intellij-jdom" . "jdom.jar")
                              ("intellij-asm" . "asm-all.jar")
                              ("intellij-annotations" . "intellij-annotations.jar")
                              ("java-jetbrains-trove4j" . "jetbrains-trove4j.jar")))
                       (list compiler-classpath
                             hawtjni-jar
                             jansi-jar
                             (string-append lib "kotlin-daemon-client.jar")
                             (string-append lib "kotlin-preloader.jar")))
                      ":"))
                    (source-directories
                     '("jps-plugin/src" "idea/idea-jps-common/src"
                       "compiler/compiler-runner/src"))
                    (sources
                     (apply append
                            (map (lambda (directory)
                                   (find-files directory "\\.(kt|java)$"))
                                 source-directories))))
               (mkdir-p "build/classes")
               (apply invoke "java" "-cp"
                      (string-append compiler-classpath ":" hawtjni-jar ":" jansi-jar)
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect" "-jvm-target" "1.8"
                      "-classpath" classpath "-d" "build/classes" sources)
               (apply invoke "javac" "-source" "8" "-target" "8"
                      "-encoding" "UTF-8" "-d" "build/classes"
                      "-cp" (string-append "build/classes:" classpath)
                      (filter (lambda (file) (string-suffix? ".java" file))
                              sources))
               (copy-recursively "jps-plugin/src/META-INF" "build/classes/META-INF")
               (mkdir-p "build/jar")
               (invoke "jar" "cf" "build/jar/kotlin-jps-plugin.jar"
                       "-C" "build/classes" "."))))
         (replace 'install (install-jars "build/jar")))))
    (home-page "https://github.com/JetBrains/kotlin")
    (synopsis "Kotlin compiler integration for IntelliJ 172's JPS")
    (description "Compiles the Kotlin JPS extension and compiler
settings and runner modules it uses.")
    (license license:asl2.0)))

(define intellij-kotlin-jps-plugin-1.1.4-3
  (intellij-kotlin-jps-plugin-package (package-source kotlin-1.1.4-3)
                                      "1.1.4-3" kotlin-1.1.4-3))

(define intellij-kotlin-jps-plugin-1.1.60
  (intellij-kotlin-jps-plugin-package
   (package-source kotlin-1.1.60-compiler) "1.1.60"
   kotlin-1.1.60-compiler))

(define intellij-kotlin-sdk-172
  (package
    (name "intellij-kotlin-sdk")
    (version "172")
    (source (package-source intellij-community-172-source))
    (build-system ant-build-system)
    (native-inputs
     `(("sdk-build-script" ,(local-file "intellij-kotlin-sdk.gant"))
       ("kotlin-bootstrap" ,kotlin-1.1.60-compiler)
       ,@(map (lambda (package) (list (package-name package) package))
              (list intellij-gant-1.9.11 intellij-ant-layout-172
                    groovy-all-2.4.12 java-commons-cli intellij-cli-parser-1.1
                    intellij-jps-standalone-builder-172 intellij-jps-builders-172
                    intellij-jps-builders-6-172 intellij-jps-model-172
                    intellij-kotlin-jps-plugin-1.1.60
                    intellij-ui-designer-jps-plugin-172 intellij-sdk-util-172
                    intellij-annotations-172 intellij-asm-172 intellij-jdom-172
                    intellij-log4j-1.2.17 intellij-jgoodies-forms-172
                    intellij-nanoxml-2.2.3 intellij-netty-jps-4.1.10
                    intellij-aether-dependency-resolver-172 intellij-idea-rt-172
                    java-protobuf-api-2.5 java-jctools-core-2.0.1
                    java-protobuf-javanano-3.0.0-alpha-5
                    java-jetbrains-trove4j maven-resolver-api
                    java-httpcomponents-httpclient java-httpcomponents-httpcore
                    java-commons-codec java-commons-logging-minimal java-slf4j-api
                    intellij-commons-httpclient-3.1 intellij-gson-2.5
                    intellij-swingx-1.6.2 intellij-velocity-1.7
                    intellij-boot-172 intellij-external-system-rt-172
                    intellij-forms-rt-172))))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'configure
           (lambda* (#:key inputs #:allow-other-keys)
             (setenv "JAVA_HOME" (assoc-ref inputs "jdk"))
             (setenv "HOME" (string-append (getcwd) "/home"))
             (mkdir-p (getenv "HOME"))
             (substitute* "platform/build-scripts/groovy/org/jetbrains/intellij/build/impl/BuildTasksImpl.groovy"
               (("ZonedDateTime.now\\(ZoneOffset.UTC\\)")
                "ZonedDateTime.ofInstant(java.time.Instant.ofEpochSecond(0), ZoneOffset.UTC)"))
             (let ((kotlin-home "build/dependencies/build/kotlin/Kotlin"))
               (mkdir-p kotlin-home)
               (symlink (assoc-ref inputs "kotlin-bootstrap")
                        (string-append kotlin-home "/kotlinc")))))
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-1))
             (let* ((home (getcwd))
                    (kotlin (assoc-ref inputs "kotlin-bootstrap"))
                    (jdk (assoc-ref inputs "jdk"))
                    (bootstrap-inputs
                     '("ant" "intellij-gant" "intellij-ant-layout"
                       "groovy-all" "java-commons-cli" "intellij-cli-parser"
                       "intellij-jps-standalone-builder" "intellij-jps-builders"
                       "intellij-jps-builders-6" "intellij-jps-model"
                       "intellij-kotlin-jps-plugin" "intellij-ui-designer-jps-plugin"
                       "intellij-sdk-util" "intellij-annotations" "intellij-asm"
                       "intellij-jdom" "intellij-log4j" "intellij-jgoodies-forms"
                       "intellij-nanoxml" "intellij-netty-jps"
                       "intellij-aether-dependency-resolver" "intellij-idea-rt"
                       "java-protobuf-api" "java-jctools-core" "java-protobuf-javanano"
                       "java-jetbrains-trove4j" "maven-resolver-api"
                       "java-httpcomponents-httpclient" "java-httpcomponents-httpcore"
                       "java-commons-codec" "java-commons-logging-minimal" "java-slf4j-api"))
                    (bootstrap-classpath
                     (append
                      (append-map (lambda (label)
                                    (find-files (assoc-ref inputs label) "\\.jar$"))
                                  bootstrap-inputs)
                      (list (string-append jdk "/lib/tools.jar"))
                      (map (lambda (jar) (string-append kotlin "/lib/" jar))
                           '("kotlin-compiler.jar" "kotlin-stdlib.jar"
                             "kotlin-reflect.jar" "kotlin-script-runtime.jar"
                             "kotlin-preloader.jar" "kotlin-daemon-client.jar"))))
                    (groovy-bootstrap "groovy-jps-bootstrap"))
               ;; Compile JPS's Groovy extension against the exact Groovy and
               ;; Eclipse compiler libraries declared by the 172 project.
               (mkdir-p groovy-bootstrap)
               (for-each
                (lambda (module)
                  (let ((classes (string-append groovy-bootstrap "/" (car module)))
                        (source-dir (string-append "plugins/groovy/" (cdr module) "/src")))
                    (mkdir-p classes)
                    (apply invoke "javac" "-source" "8" "-target" "8"
                           "-encoding" "UTF-8" "-cp"
                           (string-join
                            (append
                             (list "lib/groovy-all-2.4.6.jar"
                                   "plugins/groovy/lib/groovy-eclipse-batch-2.3.4-01.jar"
                                   "plugins/groovy/testdata/griffon/griffon-rt-1.1.0.jar"
                                   "plugins/groovy/testdata/griffon/griffon-cli-1.1.0.jar"
                                   (string-append groovy-bootstrap "/groovy-rt-constants.jar"))
                             bootstrap-classpath) ":")
                           "-d" classes (find-files source-dir "\\.java$"))
                    (when (file-exists? (string-append source-dir "/META-INF"))
                      (copy-recursively (string-append source-dir "/META-INF")
                                        (string-append classes "/META-INF")))
                    (invoke "jar" "cf"
                            (string-append groovy-bootstrap "/" (car module) ".jar")
                            "-C" classes ".")))
                '(("groovy-rt-constants" . "rt-constants")
                  ("groovy_rt" . "rt")
                  ("groovy-jps-plugin" . "jps-plugin")))
               (invoke "java" "-Xmx3g" "-Djava.awt.headless=true"
                       (string-append "-Didea.home.path=" home)
                       (string-append "-Duser.home=" (getenv "HOME"))
                       (string-append "-Djps.kotlin.home=" kotlin)
                       (string-append "-DjdkHome=" jdk)
                       (string-append "-Djdk8Home=" jdk)
                       "-Dintellij.build.target.os=linux"
                       (string-append "-Dintellij.build.output.root=" home "/sdk-build")
                       "-cp"
                       (string-join
                        (append bootstrap-classpath
                                (find-files groovy-bootstrap "\\.jar$")
                                '("build/groovy" "platform/build-scripts/groovy"))
                        ":")
                       "gant.Gant" "-f" (assoc-ref inputs "sdk-build-script") "sdk"))))
         (replace 'install
           (lambda* (#:key inputs outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (lib (string-append out "/lib"))
                    (jps (string-append out "/jps")))
               (copy-recursively "sdk/lib" lib)
               (for-each
                (lambda (plugin)
                  (copy-recursively (string-append "sdk/plugins/" plugin "/lib")
                                    (string-append out "/plugins/" plugin "/lib")))
                '("gradle" "maven" "Groovy" "junit" "testng" "IntelliLang"
                  "copyright" "properties" "java-i18n" "coverage" "java-decompiler"))
               ;; Prefer the already-built dependencies wherever their source
               ;; packages correspond to the SDK's library names.
               (for-each
                (lambda (entry)
                  (let ((target (string-append lib "/" (caddr entry))))
                    (delete-file target)
                    (symlink (string-append (assoc-ref inputs (car entry))
                                            "/share/java/" (cadr entry))
                             target)))
                '(("intellij-commons-httpclient" "commons-httpclient.jar" "commons-httpclient-3.1-patched.jar")
                  ("intellij-gson" "gson-2.5.jar" "gson-2.5.jar")
                  ("intellij-swingx" "swingx-core-1.6.2.jar" "swingx-core-1.6.2.jar")
                  ("intellij-velocity" "velocity.jar" "velocity.jar")
                  ("intellij-jdom" "jdom.jar" "jdom.jar")
                  ("intellij-asm" "asm-all.jar" "asm-all.jar")
                  ("intellij-log4j" "log4j.jar" "log4j.jar")
                  ("intellij-jgoodies-forms" "jgoodies-forms.jar" "jgoodies-forms.jar")))
               (mkdir-p jps)
               (for-each
                (lambda (jar)
                  (symlink (string-append "../lib/" jar)
                           (string-append jps "/" jar)))
                '("jps-model.jar" "jps-builders.jar" "jps-builders-6.jar"
                  "util.jar" "jdom.jar" "jgoodies-forms.jar" "log4j.jar"
                  "jna.jar" "trove4j.jar" "nanoxml-2.2.3.jar"))
               (copy-recursively "sdk/jps/test" (string-append jps "/test")))))
         (delete 'generate-jar-indices)
         (delete 'strip-jar-timestamps)
         (replace 'reorder-jar-content
           (lambda* (#:key outputs #:allow-other-keys)
             (use-modules (ice-9 popen) (srfi srfi-1))
             (for-each
              (lambda (jar)
                (let ((directory (mkdtemp "jar-contents.XXXXXX")))
                  (with-directory-excursion directory
                    (invoke "jar" "xf" jar)
                    (delete-file jar)
                    (let* ((files (find-files "." #:directories? #t))
                           (manifest "./META-INF/MANIFEST.MF")
                           (ordered (if (file-exists? manifest)
                                        (cons manifest (delete manifest files))
                                        files)))
                      (for-each (lambda (file) (utime file 0 0 0 0)) files)
                      ;; The platform JARs exceed the operating system's
                      ;; argument length limit. Feed zip the same sorted list
                      ;; via stdin instead.
                      (let ((pipe (open-pipe* OPEN_WRITE "zip" "-q" "-0" "-X" jar "-@")))
                        (for-each (lambda (file) (display file pipe) (newline pipe))
                                  ordered)
                        (unless (zero? (close-pipe pipe))
                          (error "Failed to normalize JAR" jar)))))
                  (utime jar 0 0)
                  (delete-file-recursively directory)))
              (find-files (assoc-ref outputs "out")
                          (lambda (file st)
                            (and (eq? 'regular (stat:type st))
                                 (string-suffix? ".jar" file))))))))))
    (home-page "https://github.com/JetBrains/intellij-community/tree/172")
    (synopsis "IntelliJ 172 build SDK for Kotlin")
    (description "Builds the platform and the IntelliJ plugins required by
Kotlin using a source-built JPS and Gant. The pinned upstream source archive
also supplies third-party bootstrap libraries that have not yet been packaged.")
    (license license:asl2.0)))
