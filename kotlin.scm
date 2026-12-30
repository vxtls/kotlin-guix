;;;    Copyright 2024-2025 TarCV
;;;    Copyright 2023 Emmanuel Bourg, Julien Lepiller
;;;
;;;   Licensed under the Apache License, Version 2.0 (the "License");
;;;   you may not use this file except in compliance with the License.
;;;   You may obtain a copy of the License at
;;;
;;;       http://www.apache.org/licenses/LICENSE-2.0
;;;
;;;   Unless required by applicable law or agreed to in writing, software
;;;   distributed under the License is distributed on an "AS IS" BASIS,
;;;   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
;;;   See the License for the specific language governing permissions and
;;;   limitations under the License.

(define-module (kotlin)
  #:declarative? #f
  #:use-module (guix)
  #:use-module ((guix licenses)
                #:prefix license:)
  #:use-module (gnu packages)
  #:use-module (guix build-system ant)
  #:use-module (guix build-system maven)
  #:use-module (guix build-system trivial)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module ((gnu packages base) #:select (tar))
  #:use-module (gnu packages compression)
  #:use-module (gnu packages java-compression)
  #:use-module (gnu packages java-xml)
  #:use-module (gnu packages java)
  #:use-module (gnu packages groovy)
  #:use-module (gnu packages maven)
  #:use-module (gnu packages maven-parent-pom)
  #:use-module (gnu packages node)
  #:use-module (gnu packages protobuf))

(save-module-excursion
  (lambda ()
    (load "vendor/gradle-guix/gradle.scm")))
(define gradle-package
  (@@ (gradle) gradle-bootstrap-with-gradle))

;; TODO: should intellij packages be merged, or their patches be splitted?
;; TODO: ensure (find-files "*.jar") finds only a single file
;; TODO: fix manifest configuration https://ant.apache.org/manual/Tasks/manifest.html
;; TODO: improve jar/zip cleanup
;; TODO: try using latest ASM, IJ, JDK, etc for non-public kotlin packages
;; TODO: add verification that symlink target exists
;; TODO: recheck all hashes with guix download
;; TODO: some intellij versions are not exact, fix them?
;; TODO: delete unused sources before building
;; TODO: try using just the latest intellij, asm, annotations versions
;; TODO: avoid using Java 7+ features in public kotlin packages
;; TODO: inherit source in ijsdk packages and other places
;; TODO: remove unused packages
;; TODO: refactor bootstrap chains using folding
;; TODO: is jansi-native actually needed?
;; TODO: remove jar shading
;; TODO: force hash -maps and -sets to use random iteration order to ensure reproducibility
;; TODO: avoid using ,package form in stages, replace it with (get-*-input "package")
;; TODO: `#:tests? #f` in maven-build-system should disable testCompile and check tasks

(define (link-input-jars target-dir package-names)
  `(lambda* (#:key inputs #:allow-other-keys)
     (mkdir-p ,target-dir)
     (for-each (lambda (p)
                 (let* ((allJars (find-files (assoc-ref inputs p)
                                  ;; Exclude javadoc and other variants
                                  "(^[^[:digit:]]+|[[:digit:]]|4j|api|jsr166e.+)\\.jar$"))
                        (mainJar (if (= 1
                                        (length allJars))
                                     (car allJars)
                                     (throw 'no-or-multiple-jars-found p))))
                   
                   (symlink mainJar
                            (string-append ,target-dir "/"
                                           (basename mainJar)))))
               ,package-names)))

(define (kotlin-make-flags version bootstrap-package)
  #~(list (string-append "-Dkotlin-home="
                         #$output)
          "-Dbootstrap.build.no.tests=true" ; TODO: run tests
;          "-Dgenerate.assertions=false" ; TODO: restore this
          "-Dgenerate.javadoc=false"
          "-Dshrink=false"
          (string-append "-Dbuild.number="
                         #$version)
          (string-append "-Dbootstrap.compiler.home="
                         #$bootstrap-package)))

(define (intellij-module-by-branch module-dirs version sha256sum
                                   additional-patches)
  (origin
    (method url-fetch)
    (uri (string-append
          "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
          version ".tar.gz"))
    (file-name (string-append "intellij-community-" version ".tar.gz"))
    (sha256 (base32 sha256sum))
    (patches `(,(string-append "patches/sdk-" version ".patch") ,@additional-patches))
    (modules '((guix build utils)))
    (snippet `(begin
                (delete-file-recursively "build")
                (for-each (lambda (d)
                            (copy-recursively d "module"))
                          (list ,@module-dirs))
                ;; Keep only the combined source (and ignore current/parent directory links)
                (use-modules (ice-9 ftw)
                             (ice-9 regex))
                (for-each (lambda (f)
                            (delete-file-recursively f))
                          (filter (lambda (n)
                                    (not (regexp-match? (string-match
                                                         "^(\\.+|module)$" n))))
                                  (scandir ".")))

                (for-each delete-file
                          (find-files "module"
                                      ".*\\.(a|class|exe|jar|so|zip)$"))))))

(define (kotlin-source-by-tag version sha256sum additional-patches)
  (origin
    (method url-fetch) ;url-fetch instead of git-fetch to avoid spending too much inodes on all kotlin versions
    (uri (string-append
          "https://github.com/JetBrains/kotlin/archive/refs/tags/build-"
          version ".tar.gz"))
    (file-name (string-append "kotlin-" version ".tar.gz"))
    (sha256 (base32 sha256sum))
    (patches `(,(string-append "patches/kotlin-" version ".patch") ,@additional-patches))
    (modules '((guix build utils)))
    (snippet `(for-each delete-file
                        (find-files "." ".*\\.(a|class|exe|jar|so|zip)$")))))

(define (kotlin-source-by-release version sha256sum additional-patches)
  (origin
    (method url-fetch) ;url-fetch instead of git-fetch to avoid spending too much inodes on all kotlin versions
    (uri (string-append
           "https://github.com/JetBrains/kotlin/archive/refs/tags/v"
           version ".tar.gz"))
    (file-name (string-append "kotlin-" version ".tar.gz"))
    (sha256 (base32 sha256sum))
    (patches `(,(string-append "patches/kotlin-" version ".patch") ,@additional-patches))
    (modules '((guix build utils)))
    (snippet `(for-each delete-file
                        (find-files "." ".*\\.(a|class|exe|jar|so|zip)$")))))

;; IntelliJ 172 is the source tree used by Kotlin 1.1.x.  The IDEA SDK jars
;; consumed by the Gradle build are produced from this tree.  In particular,
;; openapi.jar is assembled from the IntelliJ platform and Java API modules,
;; while idea.jar is assembled from their implementation modules.  They are
;; not a separate source project or a binary SDK download.
(define intellij-community-172-source
  (package
    (name "intellij-community-172-source")
    (version "172")
    (source
     (origin
       (method url-fetch)
       (uri "https://github.com/JetBrains/intellij-community/archive/refs/heads/172.tar.gz")
       (file-name "intellij-community-172.tar.gz")
       (sha256
        (base32 "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"))))
    (build-system trivial-build-system)
    (native-inputs (list tar gzip))
    (arguments
     (list
      #:modules '((guix build utils))
      #:builder
      #~(begin
          (use-modules (guix build utils))
          (let ((destination (string-append #$output
                                            "/share/intellij-community-172")))
            (setenv "PATH" (string-append #+(this-package-native-input "gzip")
                                          "/bin"))
            (mkdir-p destination)
            (invoke (string-append #+(this-package-native-input "tar") "/bin/tar")
                    "--extract" "--gzip" "--file" (assoc-ref %build-inputs "source")
                    "--strip-components=1" "--directory" destination)))))
    (home-page "https://github.com/JetBrains/intellij-community/tree/172")
    (synopsis "IntelliJ Community Edition 172 source tree")
    (description
     "Source tree for the IntelliJ platform used by Kotlin 1.1.x.  The
openapi.jar and idea.jar SDK artifacts are built from modules in this source
tree.")
    (license license:asl2.0)))

(define* (package-by-inheriting-kotlin-package inherited-package
                                               version
                                               sha256sum
                                               additional-patches
                                               #:key (set-native-inputs (lambda 
                                                                                (v)
                                                                          v))
                                               (set-jdk (lambda (v)
                                                          v))
                                               (set-phases (lambda (v)
                                                             v)))
  (package
    (inherit inherited-package)
    (version version)
    (source
     (kotlin-source-by-tag version sha256sum additional-patches))
    (native-inputs `(,@(set-native-inputs (package-native-inputs
                                           inherited-package))))
    (arguments
     `(,@(substitute-keyword-arguments (package-arguments inherited-package)
           ((#:jdk jdk)
            (set-jdk jdk))
           ((#:make-flags make-flags)
            (kotlin-make-flags version inherited-package))
           ((#:phases phases)
            (set-phases phases)))))))

(define* (release-package-by-inheriting-kotlin-package inherited-package
                                                       version
                                                       sha256sum
                                                       additional-patches
                                                       #:key (bootstrap-package inherited-package)
                                                       (name #f)
                                                       (set-native-inputs (lambda
                                                                                        (v)
                                                                                  v))
                                                       (set-jdk (lambda (v)
                                                                  v))
                                                       (set-phases (lambda (v)
                                                                     v)))
  (package
    (inherit inherited-package)
    (name (or name (package-name inherited-package)))
    (version version)
    (source
     (kotlin-source-by-release version sha256sum additional-patches))
    (native-inputs `(,@(set-native-inputs (package-native-inputs
                                           inherited-package))))
    (arguments
     `(,@(substitute-keyword-arguments (package-arguments inherited-package)
           ((#:jdk jdk)
            (set-jdk jdk))
           ((#:make-flags make-flags)
            (kotlin-make-flags version bootstrap-package))
           ((#:phases phases)
            (set-phases phases)))))))

(define (remove-phase-operation phase phases)
  (letrec ((quoted-phase?
            (lambda (expression)
              (equal? expression `(quote ,phase))))
           (phase-operation?
            (lambda (expression)
              (and (pair? expression)
                   (case (car expression)
                     ((add-before add-after)
                      (and (pair? (cddr expression))
                           (quoted-phase? (caddr expression))))
                     ((replace delete)
                      (and (pair? (cdr expression))
                           (quoted-phase? (cadr expression))))
                     (else #f)))))
           (walk
            (lambda (expression)
              (cond
               ((phase-operation? expression) '())
               ((pair? expression)
                (let loop ((rest expression)
                           (result '()))
                  (cond
                   ((null? rest) (reverse result))
                   ((phase-operation? (car rest))
                    (loop (cdr rest) result))
                   (else
                    (loop (cdr rest)
                          (cons (walk (car rest)) result))))))
               (else expression)))))
    (walk phases)))

(define ant-contrib
  (package
    (name "ant-contrib")
    (version "1.0b3")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://downloads.sourceforge.net/ant-contrib/ant-contrib/"
             version "/ant-contrib-" version "-src.tar.gz"))
       (sha256
        (base32 "1mxmhkqc8k7160696alsyh9gq1j9ijsi0m6kw6dzbbl4kkxklfvg"))
       (patches '("patches/ant-contrib.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "lib")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list java-commons-bcel java-commons-httpclient java-junit
                         java-xerces))
    (build-system ant-build-system)
    (arguments
     `(#:make-flags ,#~(list (string-append "-Dproject.version="
                                            #$version))
       #:build-target "dist-stage"
       #:tests? #f ;Has some broken tests
       ;; #:test-target "test"
       #:phases (modify-phases %standard-phases
                  (add-after 'unpack 'remove-ivy-dependent-task
                    ;; This task implementation depends on old Ivy
                    (lambda _
                      (delete-file
                       "src/java/net/sf/antcontrib/net/URLImportTask.java")))
                  (replace 'install
                    (install-jars "target/stage"))
                  (add-after 'install 'install-doc
                    (install-javadoc "target/stage/docs")))))
    (home-page "https://sourceforge.net/projects/ant-contrib/")
    (synopsis "Additional useful tasks and types for Ant")
    (description
     "Collection of user supplied task (like an <if> task) and a development playground for experimental tasks like a C/C++ compilation task for different compilers.")
    (license license:asl2.0)))

(define java-automaton
  (package
    (name "java-automaton")
    (version "1.12.4")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/cs-au-dk/dk.brics.automaton.git")
             (commit "75db9df045892a4c59b8994f51e5cbc60be7fdc9")))
       (file-name (git-file-name name version))
       (sha256
        (base32 "0a2xndhhb6al26kn77q1i2g9a81pzcybzdckz4818wb3s46p8ayv"))))
    (build-system ant-build-system)
    (arguments
     `(#:build-target "all"
       #:tests? #f ;This version doesn't have any tests
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'fix-javadoc
                    (lambda _
                      (substitute* "build.xml"
                        (("additionalparam=\"" all)
                         (string-append all "-notimestamp ")))))
                  (replace 'install
                    (install-jars "dist"))
                  (add-after 'install 'install-doc
                    (install-javadoc "doc")))))
    (home-page "https://www.brics.dk/automaton/")
    (synopsis "Finite-state automata and regular expressions for Java")
    (description
     "This Java package contains a DFA/NFA (finite-state automata) implementation with Unicode alphabet (UTF16) and support for the standard regular expression operations (concatenation, union, Kleene star) and a number of non-standard ones (intersection, complement, etc.).  In contrast to many other automaton/regexp packages, this package is fast, compact, and implements real, unrestricted regular operations.  It uses a symbolic representation based on intervals of Unicode characters.")
    (license license:bsd-3)))

(define-public java-cli-parser
  (package
    (name "java-cli-parser")
    (version "1.1.6")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/spullara/cli-parser.git")
             (commit (string-append "cli-parser-" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "1f29v4jcnp5nfhhj3kzlryyp0yf97iizbfk1fi8jbhvcpxdajg1w"))))
    (native-inputs (list java-junit))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "cli-parser.jar"
       #:source-dir "src/main/java"
       #:test-dir "src/test"
       #:make-flags (list "-Dant.build.javac.target=1.7")))
    (home-page "https://github.com/spullara/cli-parser")
    (synopsis
     "Tiny (10k jar) library for parsing command line arguments or property lists")
    (description
     "CLI Parser is a tiny (10k jar), super easy to use library for parsing
various kinds of command line arguments or property lists.  Using annotations
on your fields or JavaBean properties you can specify what configuration is
available.")
    (license license:asl2.0)))

;; Kotlinc doesn't require per platform classes/libraries on Linux, so this package doesn't build them
(define java-native-platform
  (package
    (name "java-native-platform")
    (version "0.10")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/gradle/native-platform.git")
             (commit version)))
       (file-name (git-file-name name version))
       (sha256
        (base32 "1r4iism4mwx2y95zawx8jmminlcp1mswn71sqwz73cpsfirq4xha"))))
    (build-system ant-build-system)
    (arguments
     '(#:jar-name "native-platform.jar"
       #:source-dir "src/main/java"
       ;; Tests depend on Groovy Spock
       #:tests? #f))
    (home-page "https://github.com/gradle/native-platform")
    (synopsis "Java bindings for various native APIs (Shared classes only)")
    (description
     "A collection of cross-platform Java APIs for various native APIs.  Currently supports OS X, Linux, Windows and FreeBSD on Intel architectures.")
    (license license:asl2.0)))

;(define-public java-proguard-4.9
;  (package
;    (name "java-proguard")
;    (version "4.9")
;    (source
;      (origin
;        (method git-fetch)
;        (uri (git-reference
;               (url "https://github.com/Guardsquare/proguard.git")
;               (commit (string-append "proguard" version))))
;        (file-name (git-file-name name version))
;        (sha256 (base32 "19wzqm17s6v4hwjam2q0ax16kf0s5ppy5v8z0fyr8imc6sga6zwf"))
;        (patches '("patches/proguard-4.9.patch"))
;        (modules '((guix build utils)))
;        (snippet
;          '(delete-file-recursively "examples"))))
;    (build-system ant-build-system)
;    (arguments
;      `(#:build-target "anttask"
;        #:jdk ,icedtea-7
;        #:make-flags (list "-buildfile" "build")
;        #:tests? #f ;; No tests
;         #:phases
;         (modify-phases %standard-phases
;           (replace 'install (install-jars "lib")))))
;    (home-page "https://www.guardsquare.com/proguard")
;    (synopsis "Java optimizer and obfuscator")
;    (description "ProGuard is a free shrinker, optimizer, obfuscator, and preverifier for Java bytecode:
;     It detects and removes unused classes, fields, methods, and attributes.
;     It optimizes bytecode and removes unused instructions.
;     It renames the remaining classes, fields, and methods using short meaningless names.
;     The resulting applications and libraries are smaller and faster.")
;    (license license:gpl2+)))

(define-public protobuf-2.5
  (package
    (inherit protobuf-2)
    (version "2.5.0")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/protocolbuffers/protobuf/releases/"
                           "download/v"
                           version
                           "/protobuf-"
                           version
                           ".tar.bz2"))
       (sha256
        (base32 "0xxn9gxhvsgzz2sgmihzf6pf75clr05mqj6218camwrwajpcbgqk"))))))

; TODO: somehow inherit from protobuf
(define-public java-protobuf-api
  (package
    (name "java-protobuf-api")
    (version "3.21.9") ; same version as protoc
    (properties '((upstream-name . "protobuf")))
    (source
      (origin
        (method url-fetch)
        ; TODO: This is probably a generated archive, replace it with the actual source once Guix has Bazel build system
        (uri (string-append "https://github.com/protocolbuffers/protobuf/releases/"
               "download/v"
               (substring version 2)
               "/protobuf-java-"
               version
               ".tar.gz"))
        (sha256
          (base32 "14kcmxrcrkfgv2wndqi1h2g3045kvis7pwm1dcrhvf3hmi5xizr7"))))
    (native-inputs (list ant
                         java-cglib
                         java-easymock-3.2
                         java-easymock-class-extension
                         java-junit
                         java-objenesis
                         protobuf))
    (build-system ant-build-system) ; TODO: replace with Maven
    (arguments
      `(#:jar-name "protobuf.jar"
         #:source-dir "java/core/src/main"
         #:tests? #f ; Tests depend on Google Truth library that is hard to package
         #:phases ,#~(modify-phases %standard-phases
                       (add-before 'build 'generate-sources
                         (lambda* (#:key inputs #:allow-other-keys)
                           (invoke
                             (string-append (assoc-ref inputs "ant") "/bin/ant")
                             (string-append "-Dprotoc=" (assoc-ref inputs "protobuf") "/bin/protoc")
                             "-Dgenerated.sources.dir=src/main/java"
                             "-Dprotobuf.source.dir=../../src"
                             "-buildfile" "java/core/generate-sources-build.xml")))
                       (add-before 'install 'install-parent
                         (install-pom-file "java/pom.xml"))
                       (add-before 'install 'install-bom
                         (install-pom-file "java/bom/pom.xml"))
                       (replace 'install
                         (install-from-pom "java/core/pom.xml")))))
    (home-page "https://protobuf.dev/")
    (synopsis
      "Java API for Protocol buffers - data encoding for remote procedure calls (RPCs)")
    (description
      "Protocol Buffers are a way of encoding structured data in an efficient
       yet extensible format.  Google uses Protocol Buffers for almost all of its
       internal RPC protocols and file formats.  This package contains Java API.")
    (license license:bsd-3)))

; TODO: inherit this package from java-protobuf-api
;; This is the latest version not requiring clients to know about StringLists
(define-public java-protobuf-api-2.5
  (package
    (name "java-protobuf-api")
    (version "2.5.0")
    (properties '((upstream-name . "protobuf")))
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/protocolbuffers/protobuf/releases/"
                           "download/v"
                           version
                           "/protobuf-"
                           version
                           ".tar.bz2"))
       (sha256
        (base32 "0xxn9gxhvsgzz2sgmihzf6pf75clr05mqj6218camwrwajpcbgqk"))))
    (native-inputs (list java-cglib
                         java-easymock-3.2
                         java-easymock-class-extension
                         java-junit
                         java-objenesis
                         protobuf-2.5))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "protobuf.jar"
       #:source-dir "java/src/main"
       #:test-dir "java/src/test"
       #:make-flags (list "-Dant.build.javac.target=1.7")
       #:phases ,#~(modify-phases %standard-phases
                     (add-before 'build 'generate-sources
                       (lambda* (#:key inputs #:allow-other-keys)
                         (invoke (string-append (assoc-ref inputs "protobuf")
                                                "/bin/protoc")
                                 "--java_out=java/src/main/java"
                                 "--proto_path=src"
                                 "src/google/protobuf/descriptor.proto")))
                     ;; must be before 'build, so that it is before 'rename-packages in the inheriting package
                     (add-before 'build 'generate-test-sources
                       (lambda* (#:key inputs #:allow-other-keys)
                         (invoke (string-append (assoc-ref inputs "protobuf")
                                                "/bin/protoc")
                          "--java_out=java/src/test/java"
                          "--proto_path=src"
                          "--proto_path=java/src/test/java"
                          "src/google/protobuf/unittest.proto"
                          "src/google/protobuf/unittest_import.proto"
                          "src/google/protobuf/unittest_import_public.proto"
                          "src/google/protobuf/unittest_mset.proto"
                          "java/src/test/java/com/google/protobuf/multiple_files_test.proto"
                          "java/src/test/java/com/google/protobuf/nested_builders_test.proto"
                          "java/src/test/java/com/google/protobuf/nested_extension.proto"
                          "java/src/test/java/com/google/protobuf/nested_extension_lite.proto"
                          "java/src/test/java/com/google/protobuf/non_nested_extension.proto"
                          "java/src/test/java/com/google/protobuf/non_nested_extension_lite.proto"
                          "java/src/test/java/com/google/protobuf/test_bad_identifiers.proto"
                          "src/google/protobuf/unittest_optimize_for.proto"
                          "src/google/protobuf/unittest_custom_options.proto"
                          "src/google/protobuf/unittest_lite.proto"
                          "src/google/protobuf/unittest_import_lite.proto"
                          "src/google/protobuf/unittest_import_public_lite.proto"
                          "src/google/protobuf/unittest_lite_imports_nonlite.proto"
                          "src/google/protobuf/unittest_enormous_descriptor.proto"
                          "src/google/protobuf/unittest_no_generic_services.proto"))))))
    (home-page "https://protobuf.dev/")
    (synopsis
     "Java API for Protocol buffers - data encoding for remote procedure calls (RPCs)")
    (description
     "Protocol Buffers are a way of encoding structured data in an efficient
      yet extensible format.  Google uses Protocol Buffers for almost all of its
      internal RPC protocols and file formats.  This package contains Java API.")
    (license license:bsd-3)))

(define java-protobuf-api-2.6.1
  (package
    (inherit java-protobuf-api-2.5)
    (version "2.6.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/protocolbuffers/protobuf/releases/"
               "download/v"
               version
               "/protobuf-"
               version
               ".tar.bz2"))
        (sha256
          (base32 "040rcs9fpv4bslhiy43v7dcrzakz4vwwpyqg4jp8bn24sl95ci7f"))))
    (native-inputs (modify-inputs (package-native-inputs java-protobuf-api-2.5)
      (replace "protobuf" protobuf-2)))
    (arguments
     `(#:jdk ,icedtea-8
       ,@(substitute-keyword-arguments (package-arguments java-protobuf-api-2.5)
         ((#:make-flags make-flags)
          `(list "-Dant.build.javac.source=1.6"
                 "-Dant.build.javac.target=1.6"))
        ((#:phases phases)
          `(modify-phases ,phases
             (replace 'generate-test-sources
               (lambda* (#:key inputs #:allow-other-keys)
                 ;; TODO: generate this from java/pom.xml
                 (invoke (string-append (assoc-ref inputs "protobuf")
                           "/bin/protoc")
                   "--java_out=java/src/test/java"
                   "--proto_path=src"
                   "--proto_path=java/src/test/java"
                   "src/google/protobuf/unittest.proto"
                   "src/google/protobuf/unittest_import.proto"
                   "src/google/protobuf/unittest_import_public.proto"
                   "src/google/protobuf/unittest_mset.proto"
                   "java/src/test/java/com/google/protobuf/lazy_fields_lite.proto"
                   "java/src/test/java/com/google/protobuf/lite_equals_and_hash.proto"
                   "java/src/test/java/com/google/protobuf/multiple_files_test.proto"
                   "java/src/test/java/com/google/protobuf/nested_builders_test.proto"
                   "java/src/test/java/com/google/protobuf/nested_extension.proto"
                   "java/src/test/java/com/google/protobuf/nested_extension_lite.proto"
                   "java/src/test/java/com/google/protobuf/non_nested_extension.proto"
                   "java/src/test/java/com/google/protobuf/non_nested_extension_lite.proto"
                   "java/src/test/java/com/google/protobuf/outer_class_name_test.proto"
                   "java/src/test/java/com/google/protobuf/outer_class_name_test2.proto"
                   "java/src/test/java/com/google/protobuf/outer_class_name_test3.proto"
                   "java/src/test/java/com/google/protobuf/test_bad_identifiers.proto"
                   "java/src/test/java/com/google/protobuf/test_check_utf8.proto"
                   "java/src/test/java/com/google/protobuf/test_check_utf8_size.proto"
                   "java/src/test/java/com/google/protobuf/test_custom_options.proto"
                   "src/google/protobuf/unittest_optimize_for.proto"
                   "src/google/protobuf/unittest_custom_options.proto"
                   "src/google/protobuf/unittest_lite.proto"
                   "src/google/protobuf/unittest_import_lite.proto"
                   "src/google/protobuf/unittest_import_public_lite.proto"
                   "src/google/protobuf/unittest_lite_imports_nonlite.proto"
                   "src/google/protobuf/unittest_enormous_descriptor.proto"
                   "src/google/protobuf/unittest_no_generic_services.proto")))
             (add-after 'build 'build-sources-jar
               (lambda _
                 (invoke "jar" "cf" "protobuf-sources.jar"
                         "-C" "java/src/main/java" ".")))
             (add-after 'build 'add-maven-metadata
               (lambda _
                 (let ((metadata-dir
                         "build/classes/META-INF/maven/com.google.protobuf/protobuf-java"))
                   (mkdir-p metadata-dir)
                   (copy-file "java/pom.xml"
                              (string-append metadata-dir "/pom.xml"))
                   (call-with-output-file
                       (string-append metadata-dir "/pom.properties")
                     (lambda (port)
                       (format port
                               "groupId=com.google.protobuf~%artifactId=protobuf-java~%version=2.6.1~%")))
                   (invoke "jar" "uf" "build/jar/protobuf.jar"
                           "-C" "build/classes" "META-INF"))))
             (add-after 'install 'install-sources-jar
               (lambda* (#:key outputs #:allow-other-keys)
                 (install-file "protobuf-sources.jar"
                               (string-append (assoc-ref outputs "out")
                                              "/share/java")))))))))))

(define java-protobuf-api-2-kotlin
  (package
    (inherit java-protobuf-api-2.5)
    (version "2.6.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/protocolbuffers/protobuf/releases/"
               "download/v"
               version
               "/protobuf-"
               version
               ".tar.bz2"))
        (sha256
          (base32 "040rcs9fpv4bslhiy43v7dcrzakz4vwwpyqg4jp8bn24sl95ci7f"))))
    (native-inputs (modify-inputs (package-native-inputs java-protobuf-api-2.5)
      (replace "protobuf" protobuf-2)))
    (arguments
      (substitute-keyword-arguments (package-arguments java-protobuf-api-2.5)
        ((#:phases phases)
          `(modify-phases ,phases
             (replace 'generate-test-sources
               (lambda* (#:key inputs #:allow-other-keys)
                 ;; TODO: generate this from java/pom.xml
                 (invoke (string-append (assoc-ref inputs "protobuf")
                           "/bin/protoc")
                   "--java_out=java/src/test/java"
                   "--proto_path=src"
                   "--proto_path=java/src/test/java"
                   "src/google/protobuf/unittest.proto"
                   "src/google/protobuf/unittest_import.proto"
                   "src/google/protobuf/unittest_import_public.proto"
                   "src/google/protobuf/unittest_mset.proto"
                   "java/src/test/java/com/google/protobuf/lazy_fields_lite.proto"
                   "java/src/test/java/com/google/protobuf/lite_equals_and_hash.proto"
                   "java/src/test/java/com/google/protobuf/multiple_files_test.proto"
                   "java/src/test/java/com/google/protobuf/nested_builders_test.proto"
                   "java/src/test/java/com/google/protobuf/nested_extension.proto"
                   "java/src/test/java/com/google/protobuf/nested_extension_lite.proto"
                   "java/src/test/java/com/google/protobuf/non_nested_extension.proto"
                   "java/src/test/java/com/google/protobuf/non_nested_extension_lite.proto"
                   "java/src/test/java/com/google/protobuf/outer_class_name_test.proto"
                   "java/src/test/java/com/google/protobuf/outer_class_name_test2.proto"
                   "java/src/test/java/com/google/protobuf/outer_class_name_test3.proto"
                   "java/src/test/java/com/google/protobuf/test_bad_identifiers.proto"
                   "java/src/test/java/com/google/protobuf/test_check_utf8.proto"
                   "java/src/test/java/com/google/protobuf/test_check_utf8_size.proto"
                   "java/src/test/java/com/google/protobuf/test_custom_options.proto"
                   "src/google/protobuf/unittest_optimize_for.proto"
                   "src/google/protobuf/unittest_custom_options.proto"
                   "src/google/protobuf/unittest_lite.proto"
                   "src/google/protobuf/unittest_import_lite.proto"
                   "src/google/protobuf/unittest_import_public_lite.proto"
                   "src/google/protobuf/unittest_lite_imports_nonlite.proto"
                   "src/google/protobuf/unittest_enormous_descriptor.proto"
                   "src/google/protobuf/unittest_no_generic_services.proto")))
             (add-before 'build 'rename-packages
               (lambda _
                 (substitute* (find-files "java/src" "\\.java$")
                   (("([^[:alnum:]])com\\.google\\.protobuf([^[:alnum:]])" all
                      before after)
                     (string-append before "org.jetbrains.kotlin.protobuf" after)))

                 (mkdir-p "java/src/test/java/org/jetbrains/kotlin")
                 (rename-file "java/src/test/java/com/google/protobuf" "java/src/test/java/org/jetbrains/kotlin/protobuf")))))))))

(define java-jetbrains-asm-4
  (package
    (inherit java-asm)
    (name "java-jetbrains-asm-4")
    (version "4.2")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://gitlab.ow2.org/asm/asm.git")
             (commit (string-append "ASM_"
                                    (string-map (lambda (c)
                                                  (if (char=? c #\.) #\_ c))
                                                version)))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "0hwapag4vxk1vrw30ck82pdldprrfa29vqcp2g2xsdmfpbh6j2qa"))))
    (synopsis "ASM library with patched Java package name")
    (propagated-inputs '())
    ;; Disable tests because base package disables them
    (arguments
     `(#:make-flags (list "-Dant.build.javac.target=1.6")
       ,@(substitute-keyword-arguments (package-arguments java-asm)
           ((#:phases phases)
            `(modify-phases ,phases
               (delete 'remove-bnd-dependency)
               (add-before 'build 'rename-packages
                 (lambda _
                   (substitute* (find-files "src" "\\.java$")
                     (("([^[:alnum:]])org\\.objectweb\\.asm([^[:alnum:]])" all
                       before after)
                      (string-append before "org.jetbrains.asm4" after)))))
               (add-after 'build-jars 'fix-jar-name
                 (lambda _
                   (rename-file (string-append "dist/asm-"
                                               ,(package-version java-asm)
                                               ".jar")
                                (string-append "dist/asm-"
                                               ,version ".jar"))))
               (replace 'fix-pom
                 (lambda _
                   (substitute* (find-files "archive" "\\.pom$")
                     (("@product.artifact@")
                      ,version)) #t)))))))))

(define java-jetbrains-asm-5
  (package
    (inherit java-asm)
    (name "java-jetbrains-asm-5")
    (version "5.2")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://gitlab.ow2.org/asm/asm.git")
             (commit (string-append "ASM_"
                                    (string-map (lambda (c)
                                                  (if (char=? c #\.) #\_ c))
                                                version)))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "155xckz8pxdlwf5rn9zhqklxqs2czgfrw6gddsjn70c5lfdmmjxj"))
       (patches
         '("patches/sdk172-asm/2_coverage_fix.patch")))) ; build-1.0.3-dev-378 and later break without this
    (synopsis "ASM library with patched Java package name")
    (propagated-inputs '())
    ;; Disable tests because base package disables them
    (arguments
     `(#:make-flags (list "-Dant.build.javac.target=1.6")
       ,@(substitute-keyword-arguments (package-arguments java-asm)
           ((#:phases phases)
            `(modify-phases ,phases
               (delete 'remove-bnd-dependency)
               (add-before 'build 'rename-packages
                 (lambda _
                   (substitute* (find-files "src" "\\.java$")
                     (("([^[:alnum:]])org\\.objectweb\\.asm([^[:alnum:]])" all
                       before after)
                      (string-append before "org.jetbrains.org.objectweb.asm"
                                     after)))))
               (add-after 'build-jars 'fix-jar-name
                 (lambda _
                   (rename-file (string-append "dist/asm-"
                                               ,(package-version java-asm)
                                               ".jar")
                                (string-append "dist/asm-"
                                               ,version ".jar"))))
               (replace 'fix-pom
                 (lambda _
                   (substitute* (find-files "archive" "\\.pom$")
                     (("@product.artifact@")
                      ,version)) #t)))))))))

(define java-jetbrains-asm-6
  ; TODO: try replacing asm-5 with this package
  ; TODO: compare with Jetbrains fork
  (package
    (inherit java-asm)
    (name "java-jetbrains-asm-5")
    (synopsis "ASM library with patched Java package name")
    (source
      (origin
        (inherit (package-source java-asm))
        (patches '("patches/sdk172-asm/1_version_check.patch"
                   "patches/sdk172-asm/2_coverage_fix.patch"
                   "patches/sdk172-asm/3_api_version.patch"))))
    ;; Disable tests because base package disables them
    (arguments
       (substitute-keyword-arguments (package-arguments java-asm)
           ((#:phases phases)
            `(modify-phases ,phases
               (add-before 'build 'rename-packages
                 (lambda _
                   (substitute* (append (find-files "src" "\\.java$") '("build.xml"))
                     (("([^[:alnum:]])org\\.objectweb\\.asm([^[:alnum:]])" all
                       before after)
                      (string-append before "org.jetbrains.org.objectweb.asm"
                                     after)))))))))))

;; Latest version not depending on Java 8 Predicate
(define java-guava-patched-20
  (package
    (inherit java-guava)
    (version "20.0")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
             (url "https://github.com/google/guava/")
             (commit (string-append "v" version))))
       (file-name (git-file-name "java-guava" version))
       (sha256
        (base32 "00h5cawdjic1vind3yivzh1f58flvm1yfmhsyqwyvmbvj1vakysp"))
       (patches '("patches/guava-20-linkedhashset.patch"))))
    ;; Guava tests depend on Truth which has cyclic dependency back on Guava, so tests are disabled for now
    (arguments
     `(#:make-flags (list "-Dant.build.javac.target=1.7")
       ,@(substitute-keyword-arguments (package-arguments java-guava)
           ((#:phases phases)
            `(modify-phases ,phases
               (add-before 'build 'remove-ijrer-imports
                 (lambda _
                   (substitute* (find-files "." "\\.java$")
                     (("import org.codehaus.mojo.animal_sniffer.IgnoreJRERequirement;")
                      ""))))
               (add-before 'check 'fix-test-target
                 (lambda _
                   (substitute* "build.xml"
                     (("\\$\\{test\\.home\\}/java")
                      "${test.home}"))))
               (delete 'install-listenablefuture-stub))))))))

(define java-guava-testlib
  (package
    (name "java-guava-testlib")
    (version (package-version java-guava))
    (source (origin
              (inherit (package-source java-guava))
              (patches '("patches/java-guava-testlib.patch"))))
    (inputs (list java-error-prone-annotations java-checkerframework-qual java-jspecify))
    (propagated-inputs (list java-junit java-guava))
    (build-system ant-build-system)
    (arguments
      `(#:tests? #f ; Guava tests depend on Truth which has cyclic dependency back on Guava, so tests are disabled for now
        #:jar-name "guava-testlib.jar"
        #:source-dir "guava-testlib/src"
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'patch-annotations
                     (lambda _
                       (substitute* (find-files "guava-testlib/src" "\\.java$")
                         (("import org.codehaus.mojo.animal_sniffer.IgnoreJRERequirement;") "")
                         (("import com.google.common.annotations.GwtCompatible;") "")
                         (("import com.google.common.annotations.GwtIncompatible;") "")
                         (("import com.google.j2objc.annotations.J2ObjCIncompatible;") "")
                         (("@GwtCompatible(\\([^)]+\\))?") "")
                         (("@GwtIncompatible(\\([^)]+\\))?") "")
                         (("@J2ObjCIncompatible(\\([^)]+\\))?") ""))))
                   (add-before 'check 'fix-test-target
                     (lambda _
                       (substitute* "build.xml"
                         (("\\$\\{test\\.home\\}/java")
                          "${test.home}"))))
                   (replace 'install (install-from-pom "guava-testlib/pom.xml")))))
    (home-page "https://github.com/google/guava/tree/master/guava-testlib")
    (synopsis "Google Testing Libraries for Java")
    (description "Guava testlib is a set of Java classes for more convenient unit testing.")
    (license license:asl2.0)))

(define java-javax-inject-java6
  (package
    (inherit java-javax-inject)
    (arguments
     `(#:jdk ,icedtea-7
       #:make-flags (list "-Dant.build.javac.target=1.6")
       ,@(package-arguments java-javax-inject)))))

(define intellij-annotations-141
  (package
    (name "intellij-annotations")
    (version "141")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"))
       (patches '("patches/sdk-141.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-annotations.jar"
       #:source-dir "platform/annotations/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.5")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Annotations")
    (description "IntelliJ Platform, annotations submodule")
    (license license:asl2.0)))

(define intellij-annotations-143
  (package
    (name "intellij-annotations")
    (version "143")
    (source
     (intellij-module-by-branch (list "platform/annotations") version
      "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"
      '()))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-annotations.jar"
       #:source-dir "module/java5/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.5")
       #:phases (modify-phases %standard-phases
                  (add-after 'unpack 'copy-module-sources
                    (lambda _
                      (copy-recursively "module/common/src" "module/java5/src"))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Annotations")
    (description "IntelliJ Platform, annotations submodule")
    (license license:asl2.0)))
(define intellij-annotations-172
  (package
    (name "intellij-annotations")
    (version "172")
    (source
     (intellij-module-by-branch (list "platform/annotations") version
      "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"
      '()))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-annotations.jar"
       #:source-dir "module/java5/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.5")
       #:phases (modify-phases %standard-phases
                  (add-after 'unpack 'copy-module-sources
                    (lambda _
                      (copy-recursively "module/common/src" "module/java5/src"))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Annotations")
    (description "IntelliJ Platform, annotations submodule")
    (license license:asl2.0)))

(define java-jsr166e-seqlock
  (let* ((name "java-jsr166e-seqlock")
         (version "1.7")
         (filename (string-append name "-" version ".java")))
    (package
      (name name)
      (version version)
      (source
       (origin
         (method url-fetch)
         (uri (string-append
               "https://gee.cs.oswego.edu/cgi-bin/viewcvs.cgi/jsr166/jsr166/src/jsr166e/extra/SequenceLock.java?revision="
               version "&view=co"))
         (file-name filename)
         (sha256
          (base32 "1pv9lnj0mb7m50r0q9790jmdrpgnlwg8803ial4z5ip9n3zhnfzh"))))
      (build-system ant-build-system)
      (arguments
       `(#:jar-name "jsr166e-seqlock.jar"
         #:source-dir "."
         #:tests? #f ;This class doesn't have tests
         #:phases ,#~(modify-phases %standard-phases
                       (add-after 'unpack 'fix-file-name
                         (lambda _
                           (rename-file #$filename "SequenceLock.java"))))))
      (home-page
       "https://gee.cs.oswego.edu/dl/concurrency-interest/index.html")
      (synopsis
       "Java implementation of a reentrant mutual exclusion Lock where each lock acquisition/release advances a sequence number")
      (description
       "Java implementation of a reentrant mutual exclusion Lock in which each lock acquisition or release advances a sequence number.  While the implentation source requires only Java6 to compile and run by relying on other jsr166e code, this packages is compiled against JDK 8 having newer implementation of the same dependencies.")
      (license license:cc0))))

(define-public java-picocontainer
  (package
    (name "java-picocontainer")
    (version "1.2")
    (source
     (origin
       (method git-fetch)
       (uri (git-reference
              (url "https://github.com/picocontainer/PicoContainer1.git")
              (commit (string-append "picocontainer-" version))))
       (file-name (git-file-name name version))
       (sha256
        (base32 "178sv2qrwr11505rvw9852642xpdcvvdzywc0wl1y8hzqicza6ja"))
       (modules '((guix build utils)
                  (ice-9 ftw)
                  (ice-9 regex)))))
    (build-system ant-build-system)
    (native-inputs (list java-jmock-1 java-junit java-xstream))
    (arguments
     `(#:jar-name "picocontainer.jar"
       #:source-dir "container/src/java"
       #:test-dir "container/src/test"
       #:make-flags (list "-Dant.build.javac.target=1.7")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'fix-ant-xml
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}")
                        (("<javac " all)
                         (string-append all "encoding=\"iso-8859-1\" "))))))))
    (home-page "http://picocontainer.com/")
    (synopsis "General purpose DI / IOC container")
    (description "General purpose DI / IOC container")
    (license license:bsd-3)))

(define java-jetbrains-trove4j
  (let ((commit "29150c19710ef1581c790d0502cf299583db7322")
        (revision "1"))
    (package
      (name "java-jetbrains-trove4j")
      (version (git-version "2016.8.24" revision commit))
      (source
       (origin
         (method git-fetch)
         (uri (git-reference
               (url "https://github.com/JetBrains/intellij-deps-trove4j.git")
               (commit commit)))
         (sha256
          (base32 "1bd3bq6i18y0i3bqqkhizqi3cb0x0ja82zk902mqyz84hx8xljwd"))
         (file-name (git-file-name name version))
         (modules '((guix build utils)))
         (snippet '(find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))))
      (native-inputs (list java-junit))
      (build-system ant-build-system)
      (arguments
       `(#:jar-name "jetbrains-trove4j.jar"
         #:source-dir "core/src"
         #:test-dir "test/src"
         #:make-flags (list "-Dant.build.javac.target=1.7")
         #:phases (modify-phases %standard-phases
                    (add-before 'build 'copy-generated-source
                      (lambda _
                        ;; TODO: Should the code be regenerated instead?
                        (copy-recursively "generated/src" "core/src")))
                    (add-before 'check 'patch-check-target
                      (lambda _
                        (substitute* "build.xml"
                          (("\\$\\{test\\.home\\}/java")
                           "")
                          (("<junit.+</junit>")
                           "<java classname=\"gnu.trove.MapTest\" failonerror=\"true\" fork=\"true\"><classpath><pathelement path=\"${env.CLASSPATH}\"/><pathelement path=\"${classes.dir}\"/><pathelement path=\"${test.classes.dir}\"/></classpath></java>")))))))
      (home-page "https://github.com/JetBrains/intellij-deps-trove4j")
      (synopsis
       "JetBrains fork of the Trove library. The Trove library provides high speed Object and primitive collections for Java")
      (description
       "The GNU Trove library has two objectives: 1. Provide \"free\" (as in \"free speech\" and \"free beer\"), fast, lightweight implementations of the java.util Collections API.  These implementations are designed to be pluggable replacements for their JDK equivalents.  2. Whenever possible, provide the same collections support for primitive types.  This gap in the JDK is often addressed by using the \"wrapper\" classes (java.lang.Integer, java.lang.Float, etc.) with Object-based collections.  For most applications, however, collections which store primitives directly will require less space and yield significant performance gains.")
      ;; Some classes are licensed under MIT variant
      (license license:lgpl2.1+))))

(define intellij-compiler-javac2-139
  (package
    (name "intellij-compiler-javac2")
    (version "139")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/26e72feacf91bfb222bec00b3139ed05aa3084b5.tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "04x2i75kqvxayykniwk2qgs6yh219hxyqjsakmj4brz0g7vjykgq"))
       (patches '("patches/sdk-139.patch"))
       (modules '((guix build utils)))
       (snippet `(begin
                   (delete-file-recursively "build")
                   (for-each (lambda (d)
                               (copy-recursively d "module"))
                             (list "java/compiler/javac2"
                                   "java/compiler/instrumentation-util"))
                   ;; Keep only the combined source (and ignore current/parent directory links)
                   (use-modules (ice-9 ftw)
                                (ice-9 regex))
                   (for-each (lambda (f)
                               (delete-file-recursively f))
                             (filter (lambda (n)
                                       (not (regexp-match? (string-match
                                                            "^(\\.+|module)$" n))))
                                     (scandir ".")))

                   (for-each delete-file
                             (find-files "module"
                                         ".*\\.(a|class|exe|jar|so|zip)$"))))))
    (propagated-inputs
      (list java-jetbrains-asm-5))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "intellij-compiler-javac2.jar"
         #:source-dir "module/src"
         #:tests? #f ; the combined modules don't have tests
         #:make-flags (list "-Dant.build.javac.target=1.5")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: compiler modules.")
    (description "IntelliJ Platform: compiler javac2 and instrumentation-util modules.")
    (license license:asl2.0)))
(define intellij-compiler-javac2-141
  (package
    (name "intellij-compiler-javac2")
    (version "141")
    (source (intellij-module-by-branch (list "java/compiler/javac2" "java/compiler/instrumentation-util")
              version "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"
              '()))
    (propagated-inputs
      (list java-jetbrains-asm-5))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "intellij-compiler-javac2.jar"
         #:source-dir "module/src"
         #:tests? #f ; the combined modules don't have tests
         #:make-flags (list "-Dant.build.javac.target=1.5")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: compiler modules.")
    (description "IntelliJ Platform: compiler javac2 and instrumentation-util modules.")
    (license license:asl2.0)))
(define intellij-compiler-javac2-143
  (package
    (name "intellij-compiler-javac2")
    (version "143")
    (source (intellij-module-by-branch (list "java/compiler/javac2" "java/compiler/instrumentation-util")
              version "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"
              '()))
    (propagated-inputs
      (list java-jetbrains-asm-5))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "intellij-compiler-javac2.jar"
         #:source-dir "module/src"
         #:tests? #f ; the combined modules don't have tests
         #:make-flags (list "-Dant.build.javac.target=1.5")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: compiler modules.")
    (description "IntelliJ Platform: compiler javac2 and instrumentation-util modules.")
    (license license:asl2.0)))
(define intellij-compiler-javac2-172
  (package
    (name "intellij-compiler-javac2")
    (version "172")
    (source (intellij-module-by-branch (list "java/compiler/javac2" "java/compiler/instrumentation-util")
              version "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"
              '()))
    (propagated-inputs
      (list java-jetbrains-asm-6))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "intellij-compiler-javac2.jar"
         #:source-dir "module/src"
         #:tests? #f ; the combined modules don't have tests
         #:make-flags (list "-Dant.build.javac.target=1.5")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: compiler modules.")
    (description "IntelliJ Platform: compiler javac2 and instrumentation-util modules.")
    (license license:asl2.0)))

(define intellij-util-rt-139
  (package
    (name "intellij-util-rt")
    (version "139")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/26e72feacf91bfb222bec00b3139ed05aa3084b5.tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "04x2i75kqvxayykniwk2qgs6yh219hxyqjsakmj4brz0g7vjykgq"))
       (patches '("patches/sdk-139.patch"
                  "patches/sdk-util-rt-139-linkedhashmap.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-141))
    (arguments
     `(#:jar-name "intellij-util-rt.jar"
       #:source-dir "platform/util-rt/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'stub-phase
                    ;; Guix doesn't like if below without this stub
                    (lambda _
                      '())))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util-rt")
    (description "IntelliJ Platform, util-rt submodule")
    (license license:asl2.0)))

(define intellij-util-rt-141
  (package
    (name "intellij-util-rt")
    (version "141")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"))
       (patches '("patches/sdk-141.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-141))
    (arguments
     `(#:jar-name "intellij-util-rt.jar"
       #:source-dir "platform/util-rt/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'stub-phase
                    ;; Guix doesn't like if below without this stub
                    (lambda _
                      '())))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util-rt")
    (description "IntelliJ Platform, util-rt submodule")
    (license license:asl2.0)))

(define intellij-util-rt-143
  (package
    (name "intellij-util-rt")
    (version "143")
    (source
     (intellij-module-by-branch (list "platform/util-rt") version
      "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"
      '()))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-143))
    (arguments
     `(#:jar-name "intellij-util-rt.jar"
       #:source-dir "module/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'stub-phase
                    ;; Guix doesn't like if below without this stub
                    (lambda _
                      '())))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util-rt")
    (description "IntelliJ Platform, util-rt submodule")
    (license license:asl2.0)))
(define intellij-util-rt-172
  (package
    (name "intellij-util-rt")
    (version "172")
    (source
     (intellij-module-by-branch (list "platform/util-rt") version
      "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"
      '()))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-172))
    (arguments
     `(#:jar-name "intellij-util-rt.jar"
       #:source-dir "module/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.5")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'stub-phase
                    ;; Guix doesn't like if below without this stub
                    (lambda _
                      '())))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util-rt")
    (description "IntelliJ Platform, util-rt submodule")
    (license license:asl2.0)))

(define intellij-util-139
  (package
    (name "intellij-util")
    (version "139")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/26e72feacf91bfb222bec00b3139ed05aa3084b5.tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "04x2i75kqvxayykniwk2qgs6yh219hxyqjsakmj4brz0g7vjykgq"))
       (patches '("patches/sdk-139.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   ;; Keep "bin/idea.properties" as it is needed for tests
                   (rename-file "bin/idea.properties" "idea.properties")
                   (delete-file-recursively "bin")
                   (mkdir "bin")
                   (rename-file "idea.properties" "bin/idea.properties")

                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))

                   ;; Delete Mac-only UI classes which are not needed for JPS
                   (delete-file
                    "platform/util/src/com/intellij/util/AppleHiDPIScaledImage.java")
                   (delete-file
                    "platform/util/src/com/intellij/util/ui/MacUIUtil.java")
                   (delete-file-recursively
                    "platform/util/src/com/intellij/ui/mac")
                   #t))))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-141 java-junit java-hamcrest-all))
    (propagated-inputs (list java-cglib
                             java-jakarta-oro
                             java-jdom
                             java-log4j-1.2-api
                             java-native-access
                             java-native-access-platform
                             java-jsr166e-seqlock
                             java-picocontainer
                             intellij-util-rt-139
                             java-jetbrains-trove4j))
    (arguments
     `(#:jar-name "intellij-util.jar"
       #:source-dir "platform/util/src"
       #:test-dir "platform/util/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'remove-tests
                    (lambda _
                      (for-each delete-file
                                (list
                                 ;; Remove a Mac only test
                                 "platform/util/testSrc/com/intellij/util/FoundationTest.java"
                                 ;; Remove tests requiring resources from other modules
                                 "platform/util/testSrc/com/intellij/util/io/zip/ReorderJarsTest.java"))))
                  (add-before 'build 'copy-resources
                    (lambda _
                      (copy-recursively "platform/util/resources"
                                        "build/classes")))
                  (add-before 'build 'copy-resources-for-tests
                    (lambda _
                      (copy-recursively "platform/platform-resources/src"
                                        "build/test-classes")
                      (copy-recursively "platform/platform-resources-en/src"
                                        "build/test-classes")))
                  (add-before 'build 'fix-test-target
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}"))))
                  (add-before 'check 'limit-test-heap
                    (lambda _
                      ;; The soft-reference tests allocate half the free heap
                      ;; at a time, up to the VM's array size limit.
                      (substitute* "build.xml"
                        (("<junit ") "<junit maxmemory=\"512m\" ")))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util")
    (description "IntelliJ Platform, util submodule")
    (license license:asl2.0)))

(define intellij-util-141
  (package
    (name "intellij-util")
    (version "141")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"))
       (patches '("patches/sdk-141.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   ;; Keep "bin/idea.properties" as it is needed for tests
                   (rename-file "bin/idea.properties" "idea.properties")
                   (delete-file-recursively "bin")
                   (mkdir "bin")
                   (rename-file "idea.properties" "bin/idea.properties")

                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))

                   ;; Delete Mac-only UI classes which are not needed for JPS
                   (delete-file
                    "platform/util/src/com/intellij/util/AppleHiDPIScaledImage.java")
                   (delete-file
                    "platform/util/src/com/intellij/util/ui/MacUIUtil.java")
                   (delete-file-recursively
                    "platform/util/src/com/intellij/ui/mac")
                   #t))))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-141 java-junit java-hamcrest-all))
    (propagated-inputs (list java-cglib
                             java-jakarta-oro
                             java-jdom
                             java-log4j-1.2-api
                             java-native-access
                             java-native-access-platform
                             java-jsr166e-seqlock
                             java-picocontainer
                             intellij-util-rt-141
                             java-jetbrains-trove4j))
    (arguments
     `(#:jar-name "intellij-util.jar"
       #:source-dir "platform/util/src"
       #:test-dir "platform/util/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'remove-tests
                    (lambda _
                      (for-each delete-file
                                (list
                                 ;; Remove a Mac only test
                                 "platform/util/testSrc/com/intellij/util/FoundationTest.java"
                                 ;; Remove tests requiring resources from other modules
                                 "platform/util/testSrc/com/intellij/util/io/zip/ReorderJarsTest.java"))))
                  (add-before 'build 'copy-resources
                    (lambda _
                      (copy-recursively "platform/util/resources"
                                        "build/classes")))
                  (add-before 'build 'copy-resources-for-tests
                    (lambda _
                      (copy-recursively "platform/platform-resources/src"
                                        "build/test-classes")
                      (copy-recursively "platform/platform-resources-en/src"
                                        "build/test-classes")))
                  (add-before 'build 'fix-test-target
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}")))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util")
    (description "IntelliJ Platform, util submodule")
    (license license:asl2.0)))

(define intellij-util-143
  (package
    (name "intellij-util")
    (version "143")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"))
       (patches '("patches/sdk-143.patch" "patches/sdk-util-143-jdom.patch"
                  "patches/sdk-util-143-remove-imgscalr.patch"
                  "patches/sdk-util-143-tests.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (rename-file "platform/util" "module")
                   ;; Keep "bin/idea.properties" as it is needed for tests
                   (rename-file "bin/idea.properties" "module/idea.properties")

                   (copy-recursively "platform/platform-resources/src"
                                     "module/test-resources")
                   (copy-recursively "platform/platform-resources-en/src"
                                     "module/test-resources")

                   ;; Keep only the module source and a required file from bin
                   (use-modules (ice-9 ftw)
                                (ice-9 regex))
                   (for-each (lambda (f)
                               (delete-file-recursively f))
                             (filter (lambda (n)
                                       (not (regexp-match? (string-match
                                                            "^(\\.+|module)$"
                                                            n))))
                                     (scandir ".")))
                   (mkdir "bin")
                   (rename-file "module/idea.properties" "bin/idea.properties")

                   (for-each delete-file
                             (find-files "module"
                                         ".*\\.(a|class|exe|jar|so|zip)$"))))))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-143 java-assertj java-junit
                         java-hamcrest-all))
    (propagated-inputs (list java-cglib
                             java-jakarta-oro
                             java-jdom
                             java-log4j-1.2-api
                             java-native-access
                             java-native-access-platform
                             java-jsr166e-seqlock
                             java-iq80-snappy
                             java-picocontainer
                             intellij-util-rt-143
                             java-jetbrains-trove4j))
    (arguments
     `(#:jar-name "intellij-util.jar"
       #:source-dir "module/src"
       #:test-dir "module/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'remove-mac-code
                    (lambda _
                      (for-each delete-file
                                (list
                                 "module/src/com/intellij/util/AppleHiDPIScaledImage.java"
                                 "module/src/com/intellij/util/ui/MacUIUtil.java"))
                      (delete-file-recursively
                       "module/src/com/intellij/ui/mac")))
                  (add-before 'build 'remove-incompatible-tests
                    (lambda _
                      (for-each delete-file
                                (list
                                 ;; Remove a Mac only test
                                 "module/testSrc/com/intellij/util/FoundationTest.java"
                                 ;; This test crashes and is hard to debug
                                 "module/testSrc/com/intellij/openapi/util/io/FileAttributesReadingTest.java"
                                 ;; This test requires almost a half of IJ SDK to run
                                 "module/testSrc/com/intellij/util/lang/ReorderJarsTest.java"))))
                  (add-before 'build 'copy-resources
                    (lambda _
                      (copy-recursively "module/resources" "build/classes")
                      (copy-recursively "module/test-resources"
                                        "build/test-classes")))
                  (add-before 'build 'fix-test-target
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}")
                        (("<junit" all)
                         (string-append all " filtertrace=\"false\""))))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util")
    (description "IntelliJ Platform, util submodule")
    (license license:asl2.0)))
(define intellij-util-172
  (package
    (name "intellij-util")
    (version "172")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"))
       (patches '("patches/sdk-172.patch" "patches/sdk-util-172-jdom.patch"
                  "patches/sdk-util-172-remove-gui-dependencies.patch"
                  "patches/sdk-util-143-tests.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (rename-file "platform/util" "module")
                   ;; Keep "bin/idea.properties" as it is needed for tests
                   (rename-file "bin/idea.properties" "module/idea.properties")

                   (copy-recursively "platform/platform-resources/src"
                                     "module/test-resources")
                   (copy-recursively "platform/platform-resources-en/src"
                                     "module/test-resources")

                   ;; Keep only the module source and a required file from bin
                   (use-modules (ice-9 ftw)
                                (ice-9 regex))
                   (for-each (lambda (f)
                               (delete-file-recursively f))
                             (filter (lambda (n)
                                       (not (regexp-match? (string-match
                                                            "^(\\.+|module)$"
                                                            n))))
                                     (scandir ".")))
                   (mkdir "bin")
                   (rename-file "module/idea.properties" "bin/idea.properties")

                   (for-each delete-file
                             (find-files "module"
                                         ".*\\.(a|class|exe|jar|so|zip)$"))))))
    (build-system ant-build-system)
    (native-inputs (list intellij-annotations-172 java-assertj java-junit
                         java-hamcrest-all))
    (propagated-inputs (list java-cglib
                             java-jakarta-oro
                             java-jdom
                             java-log4j-1.2-api
                             java-native-access
                             java-native-access-platform
                             java-jsr166e-seqlock
                             java-iq80-snappy
                             java-picocontainer
                             intellij-util-rt-172
                             java-jetbrains-trove4j))
    (arguments
     `(#:jar-name "intellij-util.jar"
       #:source-dir "module/src"
       #:test-dir "module/testSrc"
       ; 1.6 is the original target, but >=1.8 is required for tests
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'remove-ui-code
                    (lambda _
                      (for-each delete-file
                                (list
                                 "module/src/com/intellij/util/AppleHiDPIScaledImage.java"
                                 "module/src/com/intellij/util/ui/MacUIUtil.java"
                                 "module/src/com/intellij/util/SVGLoader.java"))
                      (delete-file-recursively
                       "module/src/com/intellij/ui/mac")))
                  (add-before 'build 'remove-incompatible-tests
                    (lambda _
                      (for-each delete-file
                                (list
                                 ;; Remove a Mac only test
                                 "module/testSrc/com/intellij/util/FoundationTest.java"
                                 ;; This test crashes and is hard to debug
                                 "module/testSrc/com/intellij/openapi/util/io/FileAttributesReadingTest.java"
                                 ;; These test require almost a half of IJ SDK to run
                                 "module/testSrc/com/intellij/util/lang/ReorderJarsTest.java"
                                 "module/testSrc/com/intellij/util/lang/UrlClassLoaderTest.java"
                                 ;; These tests are for classes from a different module
                                 "module/testSrc/com/intellij/openapi/util/BuildNumberTest.java"
                                 "module/testSrc/com/intellij/openapi/util/BuildRangeTest.java"
                                 "module/testSrc/com/intellij/util/pico/IdeaPicoContainerTest.java"))))
                  (add-before 'build 'copy-resources
                    (lambda _
                      (copy-recursively "module/resources" "build/classes")
                      (copy-recursively "module/test-resources"
                                        "build/test-classes")))
                  (add-before 'build 'fix-test-target
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}")
                        (("<junit" all)
                         (string-append all " filtertrace=\"false\""))
                        (("</junit>" all)
                         (string-append "<assertions><enable/></assertions>" all))))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ Platform: Util")
    (description "IntelliJ Platform, util submodule")
    (license license:asl2.0)))

(define intellij-jps-model-api-139
  (package
    (name "intellij-jps-model-api")
    (version "139")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/26e72feacf91bfb222bec00b3139ed05aa3084b5.tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "04x2i75kqvxayykniwk2qgs6yh219hxyqjsakmj4brz0g7vjykgq"))
       (patches '("patches/sdk-139.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list intellij-annotations-141))
    (propagated-inputs (list intellij-util-rt-139))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-api.jar"
       #:source-dir "jps/model-api/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.6")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model API")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-api' submodule.")
    (license license:asl2.0)))

(define intellij-jps-model-api-141
  (package
    (name "intellij-jps-model-api")
    (version "141")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"))
       (patches '("patches/sdk-141.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list intellij-annotations-141))
    (propagated-inputs (list intellij-util-rt-141))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-api.jar"
       #:source-dir "jps/model-api/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.6")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model API")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-api' submodule.")
    (license license:asl2.0)))

(define intellij-jps-model-api-143
  (package
    (name "intellij-jps-model-api")
    (version "143")
    (source
     (intellij-module-by-branch (list "jps/model-api") version
      "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"
      '()))
    (native-inputs (list intellij-annotations-143))
    (propagated-inputs (list intellij-util-rt-143))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-api.jar"
       #:source-dir "module/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.6")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model API")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-api' submodule.")
    (license license:asl2.0)))
(define intellij-jps-model-api-172
  (package
    (name "intellij-jps-model-api")
    (version "172")
    (source
     (intellij-module-by-branch (list "jps/model-api") version
      "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"
      '()))
    (native-inputs (list intellij-annotations-172))
    (propagated-inputs (list intellij-util-rt-172))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-api.jar"
       #:source-dir "module/src"
       #:tests? #f ;This module doesn't have tests
       #:make-flags (list "-Dant.build.javac.target=1.8")))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model API")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-api' submodule.")
    (license license:asl2.0)))

(define intellij-jps-model-impl-139
  (package
    (name "intellij-jps-model-impl")
    (version "139")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/26e72feacf91bfb222bec00b3139ed05aa3084b5.tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "04x2i75kqvxayykniwk2qgs6yh219hxyqjsakmj4brz0g7vjykgq"))
       (patches '("patches/sdk-139.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list intellij-annotations-141))
    (propagated-inputs (list intellij-jps-model-api-139 intellij-util-139))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-impl.jar"
       #:source-dir "jps/model-impl/src"
       ;; tests require testFramework module that is hard to separate from UI and other things not needed for Kotlin
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'fix-test-target
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}"))))
                  (add-after 'build 'copy-metadata
                    (lambda _
                      (copy-recursively "jps/model-impl/src/META-INF"
                                        "build/classes/META-INF"))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model implementation")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-impl' submodule.")
    (license license:asl2.0)))

(define intellij-jps-model-impl-141
  (package
    (name "intellij-jps-model-impl")
    (version "141")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"))
       (patches '("patches/sdk-141.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list intellij-annotations-141))
    (propagated-inputs (list intellij-jps-model-api-141 intellij-util-141))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-impl.jar"
       #:source-dir "jps/model-impl/src"
       ;; tests require testFramework module that is hard to separate from UI and other things not needed for Kotlin
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'fix-test-target
                    (lambda _
                      (substitute* "build.xml"
                        (("\\$\\{test\\.home\\}/java")
                         "${test.home}"))))
                  (add-after 'build 'copy-metadata
                    (lambda _
                      (copy-recursively "jps/model-impl/src/META-INF"
                                        "build/classes/META-INF"))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model implementation")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-impl' submodule.")
    (license license:asl2.0)))

(define intellij-jps-model-impl-143
  (package
    (name "intellij-jps-model-impl")
    (version "143")
    (source
     (intellij-module-by-branch (list "jps/model-impl") version
      "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"
      '()))
    (native-inputs (list intellij-annotations-143))
    (propagated-inputs (list intellij-jps-model-api-143 intellij-util-143))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-impl.jar"
       #:source-dir "module/src"
       ;; tests require testFramework module that is hard to separate from UI and other things not needed for Kotlin
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases (modify-phases %standard-phases
                  (add-after 'build 'copy-metadata
                    (lambda _
                      (copy-recursively "jps/model-impl/src/META-INF"
                                        "build/classes/META-INF"))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model implementation")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-impl' submodule.")
    (license license:asl2.0)))
(define intellij-jps-model-impl-172
  (package
    (name "intellij-jps-model-impl")
    (version "172")
    (source
     (intellij-module-by-branch (list "jps/model-impl") version
      "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"
      '()))
    (native-inputs (list intellij-annotations-172))
    (propagated-inputs (list intellij-jps-model-api-172 intellij-util-172))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-jps-model-impl.jar"
       #:source-dir "module/src"
       ;; tests require testFramework module that is hard to separate from UI and other things not needed for Kotlin
       #:tests? #f
       #:make-flags (list "-Dant.build.javac.target=1.8")
       #:phases (modify-phases %standard-phases
                  (add-after 'build 'copy-metadata
                    (lambda _
                      (copy-recursively "jps/model-impl/src/META-INF"
                                        "build/classes/META-INF"))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "JetBrains Java Project System: Model implementation")
    (description
     "Gant based build framework + dsl, with declarative project structure definition and automatic IntelliJ IDEA projects build.  This package contains 'model-impl' submodule.")
    (license license:asl2.0)))

(define intellij-core-kotlin-139
  (package
    (name "intellij-core-kotlin")
    (version "139")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/26e72feacf91bfb222bec00b3139ed05aa3084b5.tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "04x2i75kqvxayykniwk2qgs6yh219hxyqjsakmj4brz0g7vjykgq"))
       (patches '("patches/sdk-139.patch"
                  "patches/sdk-core-139-compatibility.patch")) ;TODO: is compat patch still needed?
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list intellij-annotations-141 java-jmock-1 java-junit
                         java-hamcrest-all unzip))
    (propagated-inputs (list java-automaton
                             java-javax-inject-java6
                             java-jetbrains-asm-4
                             java-jetbrains-asm-5
                             java-iq80-snappy
                             java-xstream
                             intellij-jps-model-impl-139
                             intellij-util-139))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-core.jar"
       ;; Tests depend on JUnit compiled with default GUIX JDK, so use the same JDK here
       #:source-dir "combined/src"
       #:test-dir "combined/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases ,#~(modify-phases %standard-phases
                     (add-after 'unpack 'copy-module-sources
                       (lambda _
                         (copy-recursively "java/java-psi-api/src"
                                           "combined/src") ;This module doesn't have tests
                         (copy-recursively "java/java-psi-impl/gen"
                                           "combined/src") ;TODO: should these sources be regenerated?
                         (copy-recursively "java/java-psi-impl/src"
                                           "combined/src") ;This module doesn't have tests
                         (copy-recursively "platform/boot/src" "combined/src") ;This module doesn't have tests
                         (copy-recursively "platform/core-api/src"
                                           "combined/src") ;This module doesn't have tests
                         (copy-recursively "platform/core-impl/src"
                                           "combined/src") ;This module doesn't have tests

                         (copy-recursively "platform/extensions/src"
                                           "combined/src")
                         (copy-recursively "platform/extensions/testSrc"
                                           "combined/testSrc")))
                     (add-after 'unpack 'copy-module-messages
                       (lambda _
                         (copy-recursively "java/java-psi-api/src/messages"
                                           "build/classes/messages")
                         (copy-recursively "java/java-psi-impl/src/messages"
                                           "build/classes/messages")))
                     (add-after 'unpack 'copy-module-metadata
                       (lambda _
                         (copy-recursively "platform/boot/src/META-INF"
                                           "build/classes/META-INF")))
                     (add-before 'build 'fix-test-target
                       (lambda _
                         (substitute* "build.xml"
                           (("\\$\\{test\\.home\\}/java")
                            "${test.home}"))))
                     (add-before 'build 'unzip-jars
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "build/classes")
                         (for-each (lambda (p)
                                     (let ((jars (find-files (assoc-ref inputs
                                                              p)
                                                  ;; Exclude javadoc and other variants
                                                  "([[:digit:]]|^[^[:digit:]]+)\\.jar$")))

                                       (invoke (string-append #$unzip
                                                              "/bin/unzip")
                                               (if (= 1
                                                      (length jars))
                                                   (car jars)
                                                   (throw 'multiple-jars-found
                                                          p))
                                               "-d"
                                               "build/classes"
                                               ;; These files are generated by 'jar' target for each jar file it creates
                                               "-x"
                                               "META-INF/INDEX.LIST"
                                               "META-INF/MANIFEST.MF")))
                                   (list "java-jdom"
                                         "java-javax-inject"

                                         "intellij-jps-model-api"
                                         "intellij-jps-model-impl"
                                         "intellij-util"
                                         "intellij-util-rt")))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ platform: parts required for kotlin")
    (description
     "This package provides minimal set of modules needed for compiling kotlinc and standard libraries.")
    (license license:asl2.0)))

(define intellij-core-kotlin-141
  (package
    (name "intellij-core-kotlin")
    (version "141")
    (source
     (origin
       (method url-fetch)
       (uri (string-append
             "https://github.com/JetBrains/intellij-community/archive/refs/heads/"
             version ".tar.gz"))
       (file-name (string-append "intellij-community-" version ".tar.gz"))
       (sha256
        (base32 "1s2ys8k7jnr9v05765ql5rk94wnfy18grdiyvynb7pskn96x5jj4"))
       (patches '("patches/sdk-141.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (delete-file-recursively "bin")
                   (delete-file-recursively "lib")
                   (delete-file-recursively "plugins")
                   (delete-file-recursively "python")
                   (for-each delete-file
                             (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                   #t))))
    (native-inputs (list intellij-annotations-141 java-jmock-1 java-junit
                         java-hamcrest-all unzip))
    (propagated-inputs (list java-automaton
                             java-guava-patched-20
                             java-javax-inject-java6
                             java-jetbrains-asm-4
                             java-jetbrains-asm-5
                             java-iq80-snappy
                             java-xstream
                             intellij-jps-model-impl-141
                             intellij-util-141))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-core.jar"
       ;; Tests depend on JUnit compiled with default GUIX JDK, so use the same JDK here
       #:source-dir "combined/src"
       #:test-dir "combined/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases ,#~(modify-phases %standard-phases
                     (add-after 'unpack 'copy-module-sources
                       (lambda _
                         (copy-recursively "java/java-psi-api/src"
                                           "combined/src") ;This module doesn't have tests
                         (copy-recursively "java/java-psi-impl/gen"
                                           "combined/src") ;TODO: should these sources be regenerated?
                         (copy-recursively "java/java-psi-impl/src"
                                           "combined/src") ;This module doesn't have tests
                         (copy-recursively "platform/boot/src" "combined/src") ;This module doesn't have tests
                         (copy-recursively "platform/core-api/src"
                                           "combined/src") ;This module doesn't have tests
                         (copy-recursively "platform/core-impl/src"
                                           "combined/src") ;This module doesn't have tests

                         (copy-recursively "platform/extensions/src"
                                           "combined/src")
                         (copy-recursively "platform/extensions/testSrc"
                                           "combined/testSrc")))
                     (add-after 'unpack 'copy-module-messages
                       (lambda _
                         (copy-recursively "java/java-psi-api/src/messages"
                                           "build/classes/messages")
                         (copy-recursively "java/java-psi-impl/src/messages"
                                           "build/classes/messages")))
                     (add-after 'unpack 'copy-module-metadata
                       (lambda _
                         (copy-recursively "platform/boot/src/META-INF"
                                           "build/classes/META-INF")))
                     (add-before 'build 'fix-test-target
                       (lambda _
                         (substitute* "build.xml"
                           (("\\$\\{test\\.home\\}/java")
                            "${test.home}"))))
                     (add-before 'build 'unzip-jars
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "build/classes")
                         (for-each (lambda (p)
                                     (let ((jars (find-files (assoc-ref inputs
                                                              p)
                                                  ;; Exclude javadoc and other variants
                                                  "([[:digit:]]|^[^[:digit:]]+)\\.jar$")))

                                       (invoke (string-append #$unzip
                                                              "/bin/unzip")
                                               (if (= 1
                                                      (length jars))
                                                   (car jars)
                                                   (throw 'multiple-jars-found
                                                          p))
                                               "-d"
                                               "build/classes"
                                               ;; These files are generated by 'jar' target for each jar file it creates
                                               "-x"
                                               "META-INF/INDEX.LIST"
                                               "META-INF/MANIFEST.MF")))
                                   (list "java-jdom"
                                         "java-javax-inject"

                                         "intellij-jps-model-api"
                                         "intellij-jps-model-impl"
                                         "intellij-util"
                                         "intellij-util-rt")))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ platform: parts required for kotlin")
    (description
     "This package provides minimal set of modules needed for compiling kotlinc and standard libraries.")
    (license license:asl2.0)))

(define intellij-core-kotlin-143
  (package
    (name "intellij-core-kotlin")
    (version "143")
    (source
     (intellij-module-by-branch (list "java/java-psi-api"
                                      "java/java-psi-impl"
                                      "platform/boot"
                                      "platform/core-api"
                                      "platform/core-impl"
                                      "platform/extensions") version
      "0n52rkag7iav3lxzmvqbfg3ngw7rymfzhaxj6jshfdw9yw2x45pj"
      '("patches/sdk-core-143-jdom.patch"
        "patches/sdk-core-143-remove-mac.patch")))
    (native-inputs (list intellij-annotations-143 java-jmock-1 java-junit
                         java-hamcrest-all unzip))
    (propagated-inputs (list java-automaton
                             java-guava-patched-20
                             java-javax-inject-java6
                             java-jetbrains-asm-4
                             java-jetbrains-asm-5
                             java-iq80-snappy
                             java-xstream
                             intellij-jps-model-impl-143
                             intellij-util-143))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-core.jar"
       ;; Tests depend on JUnit compiled with default GUIX JDK, so use the same JDK here
       #:source-dir "module/src"
       #:test-dir "module/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.6")
       #:phases ,#~(modify-phases %standard-phases
                     (add-after 'unpack 'copy-generated-sources
                       (lambda _
                         (copy-recursively "module/gen" "module/src"))) ;TODO: should these sources be regenerated?
                     (add-after 'unpack 'copy-module-messages
                       (lambda _
                         (copy-recursively "module/src/messages"
                                           "build/classes/messages")))
                     (add-after 'unpack 'copy-module-metadata
                       (lambda _
                         (copy-recursively "module/src/META-INF"
                                           "build/classes/META-INF")))
                     (add-before 'build 'fix-test-target
                       (lambda _
                         (substitute* "build.xml"
                           (("\\$\\{test\\.home\\}/java")
                            "${test.home}"))))
                     (add-before 'build 'unzip-jars
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "build/classes")
                         (for-each (lambda (p)
                                     (let ((jars (find-files (assoc-ref inputs
                                                              p)
                                                  ;; Exclude javadoc and other variants
                                                  "([[:digit:]]|^[^[:digit:]]+)\\.jar$")))

                                       (invoke (string-append #$unzip
                                                              "/bin/unzip")
                                               (if (= 1
                                                      (length jars))
                                                   (car jars)
                                                   (throw 'multiple-jars-found
                                                          p))
                                               "-d"
                                               "build/classes"
                                               ;; These files are generated by 'jar' target for each jar file it creates
                                               "-x"
                                               "META-INF/INDEX.LIST"
                                               "META-INF/MANIFEST.MF")))
                                   (list "java-jdom"
                                         "java-javax-inject"

                                         "intellij-jps-model-api"
                                         "intellij-jps-model-impl"
                                         "intellij-util"
                                         "intellij-util-rt")))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ platform: parts required for kotlin")
    (description
     "This package provides minimal set of modules needed for compiling kotlinc and standard libraries.")
    (license license:asl2.0)))
(define intellij-core-kotlin-172
  (package
    (name "intellij-core-kotlin")
    (version "172")
    (source
     (intellij-module-by-branch (list "java/java-psi-api"
                                      "java/java-psi-impl"
                                      "platform/boot"
                                      "platform/core-api"
                                      "platform/core-impl"
                                      "platform/extensions") version
      "08r1q6wrx6h1w6aw9m9pr6sky2r3bmn25chaxs7jp7ryw8r3205n"
      '("patches/sdk-core-172-jdom.patch"
        "patches/sdk-core-143-remove-mac.patch"
        "patches/sdk-core-172.patch"
        "patches/sdk-core-172-asm.patch"
        "patches/sdk-core-172-remove-streamex.patch")))
    (native-inputs (list intellij-annotations-172 java-jmock-1 java-junit
                         java-hamcrest-all unzip))
    (propagated-inputs (list java-automaton
                             java-cglib
                             java-guava-patched-20
                             java-javax-inject-java6
                             java-jetbrains-asm-4
                             java-jetbrains-asm-6
                             java-iq80-snappy
                             java-xstream
                             intellij-jps-model-impl-172
                             intellij-util-172))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "intellij-core.jar"
       ;; Tests depend on JUnit compiled with default GUIX JDK, so use the same JDK here
       #:source-dir "module/src"
       #:test-dir "module/testSrc"
       #:make-flags (list "-Dant.build.javac.target=1.8")
       #:phases ,#~(modify-phases %standard-phases
                     (add-after 'unpack 'copy-generated-sources
                       (lambda _
                         (copy-recursively "module/gen" "module/src"))) ;TODO: should these sources be regenerated?
                     (add-after 'unpack 'copy-module-messages
                       (lambda _
                         (copy-recursively "module/src/messages"
                                           "build/classes/messages")))
                     (add-after 'unpack 'copy-module-metadata
                       (lambda _
                         (copy-recursively "module/src/META-INF"
                                           "build/classes/META-INF")))
                     (add-before 'build 'fix-test-target
                       (lambda _
                         (substitute* "build.xml"
                           (("\\$\\{test\\.home\\}/java")
                            "${test.home}"))))
                     (add-before 'build 'unzip-jars
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "build/classes")
                         (for-each (lambda (p)
                                     (let ((jars (find-files (assoc-ref inputs
                                                              p)
                                                  ;; Exclude javadoc and other variants
                                                  "([[:digit:]]|^[^[:digit:]]+)\\.jar$")))

                                       (invoke (string-append #$unzip
                                                              "/bin/unzip")
                                               (if (= 1
                                                      (length jars))
                                                   (car jars)
                                                   (throw 'multiple-jars-found
                                                          p))
                                               "-d"
                                               "build/classes"
                                               ;; These files are generated by 'jar' target for each jar file it creates
                                               "-x"
                                               "META-INF/INDEX.LIST"
                                               "META-INF/MANIFEST.MF")))
                                   (list "java-jdom"
                                         "java-javax-inject"

                                         "intellij-jps-model-api"
                                         "intellij-jps-model-impl"
                                         "intellij-util"
                                         "intellij-util-rt")))))))
    (home-page "https://www.jetbrains.com/opensource/idea/")
    (synopsis "IntelliJ platform: parts required for kotlin")
    (description
     "This package provides minimal set of modules needed for compiling kotlinc and standard libraries.")
    (license license:asl2.0)))

(define kotlin-0.6.786-bootstrap
  (package
    (name "kotlin")
    (version "0.6.786")
    (source
     (kotlin-source-by-tag version
      "1kdylhafh978hwdl2xmis7j9cp7wbma9ghkaci5p4nqzkr4qi383"
      '("patches/kotlin-0.6.786-sdk-139.patch")))
    (native-inputs (list ant
                         ant-contrib
                         java-cli-parser
                         java-jline-2
                         java-guava-patched-20
                         java-javax-inject-java6
                         java-protobuf-api-2.5
                         intellij-annotations-141
                         intellij-compiler-javac2-139
                         intellij-core-kotlin-139
                         intellij-jps-model-impl-139))
    (propagated-inputs '()) ;TODO: this means do not propagate anything, right?
    (build-system ant-build-system)
    (arguments
     `(#:build-target "dist"
       #:jdk ,icedtea-7
       #:make-flags ,#~(list (string-append "-Dkotlin-home="
                                            #$output)
                               ; TODO: restore "-Dgenerate.assertions=false"
                             "-Dgenerate.javadoc=false"
                             "-Dshrink=false"
                             (string-append "-Dbuild.number="
                                            #$version))
       #:tests? #f
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'remove-js-compiler-cli
                    (lambda _
                      (delete-file-recursively
                       "compiler/cli/src/org/jetbrains/jet/cli/js")))
                  (add-before 'build 'remove-js-compiler
                    (lambda _
                      (delete-file-recursively "js")
                      (mkdir-p "js/js.translator/lib")
                      (mkdir-p "js/js.translator/src")))
                  (add-before 'build 'fix-jar-task
                    (lambda _
                      (substitute* "build.xml"
                        ;; 'level' should work even for targets enabling 'compress'
                        (("<(jar|jarjar) " all)
                          (string-append all "level=\"0\" modificationtime=\"0\" ")))))
                  (add-before 'build 'remove-targets
                    (lambda _
                      (substitute* "build.xml"
                        ((",android-compiler-plugin(,|\")" _ after)
                         after)
                        ((",androidSdkAnnotations(,|\")" _ after)
                         after)
                        ((",android-sdk-annotations(,|\")" _ after)
                         after)
                        ((",compilerSources(,|\")" _ after)
                         after)
                        ((",compiler-sources(,|\")" _ after)
                         after)
                        ((",daemon-client(,|\")" _ after)
                         after)
                        ((",j2kConverter(,|\")" _ after)
                         after)
                        ((",jslib(,|\")" _ after)
                         after)
                        ((",runtime_sources(,|\")" _ after)
                         after))))
                  (add-before 'build 'fix-value-order
                    ;; fix non-determenistic bytecode generation caused by random iteration order of basic hash maps and sets
                    (lambda _
                      (with-fluids ((%default-port-encoding "ISO-8859-1"))
                                   (substitute* (find-files "."
                                                            "\\.(java|kt)$")
                                     (("([^_[:alnum:]]|new)Hash(Map|Set)" all
                                       prefix suffix)
                                      (string-append prefix "LinkedHash"
                                                     suffix))))

                      (use-modules (ice-9 string-fun))
                      (for-each (lambda (f)
                                  (rename-file f
                                               (string-replace-substring f
                                                "Hash" "LinkedHash")))
                                (find-files "."
                                 "(^|[^_[:alnum:]]|new)Hash(Map|Set)"))))
                  (add-before 'build 'disable-classpath-from-env
                    (lambda _
                      (substitute* "build.xml"
                        (("<project[^>]+>" all)
                         (string-append all
                          "<property name=\"build.sysclasspath\" value=\"ignore\"/>")))))
                  (add-before 'build 'update-asm
                    (lambda _
                      (substitute* (find-files "." "\\.(java|kt)$")
                        (("([^[:alnum:]])org\\.jetbrains\\.asm4([^[:alnum:]])"
                          _ before after)
                         (string-append before
                                        "org.jetbrains.org.objectweb.asm"
                                        after))
                        (("(new InstructionAdapter\\()(.+\\)[[:space:]]+\\{[[:space:]]*)$"
                          _ before after)
                         (string-append before
                          "org.jetbrains.org.objectweb.asm.Opcodes.ASM4, "
                          after))
                        (("(new MethodNode\\()(.+\\)[[:space:]]+\\{[[:space:]]*)$"
                          _ before after)
                         (string-append before
                          "org.jetbrains.org.objectweb.asm.Opcodes.ASM4, "
                          after)))))
                  (add-before 'build 'prepare-ant-lib
                    (lambda* (#:key inputs #:allow-other-keys)
                      ;; build.xml expects exact file names in dependencies directory
                      (mkdir-p "dependencies")
                      (symlink (string-append (assoc-ref inputs "ant")
                                              "/lib/ant.jar")
                               "dependencies/ant.jar")))
                  (add-before 'build 'prepare-dependencies
                    (lambda* (#:key inputs #:allow-other-keys)
                      ;; build.xml expects exact file names in dependencies directory
                      (mkdir-p "dependencies")
                      (symlink (string-append (assoc-ref inputs "java-jline")
                                              "/share/java/jline.jar")
                               "dependencies/jline.jar")
                      (symlink (string-append (assoc-ref inputs
                                                         "java-cli-parser")
                                              "/share/java/cli-parser.jar")
                               "dependencies/cli-parser-1.1.1.jar")))
                  (add-before 'build 'prepare-idea-core-libs
                    (lambda* (#:key inputs #:allow-other-keys)
                      ;; build.xml expects exact file names in dependencies directory
                      (mkdir-p "ideaSDK/core")
                      (for-each (lambda (p)
                                  (let* ((allJars (find-files (assoc-ref
                                                               inputs p)
                                                   ;; Exclude javadoc and other variants
                                                   "(^[^[:digit:]]+|[[:digit:]]|4j|api)\\.jar$"))
                                         (mainJar (if (= 1
                                                         (length allJars))
                                                      (car allJars)
                                                      (throw 'no-or-multiple-jars-found
                                                             p))))

                                    (symlink mainJar
                                             (string-append "ideaSDK/core/"
                                                            (basename mainJar)))))
                                (list "java-cli-parser"
                                      "java-guava"
                                      "java-jetbrains-asm-5"
                                      "intellij-annotations"
                                      "intellij-core-kotlin"
                                      "java-picocontainer"
                                      "java-jetbrains-trove4j"))))
                  (add-before 'build 'prepare-protobuf-lib
                    (lambda* (#:key inputs #:allow-other-keys)
                      ;; build.xml expects exact file names in ideaSDK/lib
                      (mkdir-p "ideaSDK/lib")
                      (symlink (string-append (assoc-ref inputs
                                                         "java-protobuf-api")
                                              "/share/java/protobuf.jar")
                               "ideaSDK/lib/protobuf-2.5.0.jar") #t))

                  (delete 'install) ;already implemented in build.xml

                  ;; add-after+delete to ease restoring the phase in inheriting packages:
                  ;; TODO: restore all these in the public package
                  ;; distribution jars don't depend on any packages anyway
                  (add-after 'generate-jar-indices 'generate-jar-indices-stub
                    (lambda _
                      #t))
                  (delete 'generate-jar-indices)
                  ;; jar task is configured to be reproducible instead and also no 'generate-jar-indices' phase
                  (add-after 'reorder-jar-content 'reorder-jar-content-stub
                    (lambda _
                      #t))
                  (delete 'reorder-jar-content)
                  ;; not needed when no 'generate-jar-indices' phase
                  (add-after 'strip-jar-timestamps 'strip-jar-timestamps-stub
                    (lambda _
                      #t))
                  (delete 'strip-jar-timestamps))))
    (home-page "https://kotlinlang.org/")
    (synopsis "Kotlin programming language")
    (description "Kotlin programming language")
    (license license:asl2.0)))

(define kotlin-0.6.1364-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.6.786-bootstrap
   "0.6.1364"
   "13swfp7v6rwjfwdjps0bykk15yss68d8c36q7pmbzd0pakh156ch"
   '("patches/kotlin-0.6.786-sdk-139.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (replace 'prepare-ant-lib
                       (lambda* (#:key inputs #:allow-other-keys)
                         ;; build.xml expects exact file names in dependencies directory
                         (mkdir-p "dependencies/ant-1.7/lib")
                         (symlink (string-append (assoc-ref inputs "ant")
                                                 "/lib/ant.jar")
                                  "dependencies/ant-1.7/lib/ant.jar")))
                     (add-after 'prepare-idea-core-libs 'prepare-idea-core-libs-log4j-api
                       (lambda* (#:key inputs #:allow-other-keys)
                         (let* ((p "java-log4j-1.2-api")
                                (allJars (find-files (assoc-ref inputs p)
                                          ;; Exclude javadoc and other variants
                                          "(^[^[:digit:]]+|[[:digit:]]|4j|api)\\.jar$"))
                                (mainJar (if (= 1
                                                (length allJars))
                                             (car allJars)
                                             (throw 'no-or-multiple-jars-found
                                                    p))))
                           (symlink mainJar
                                    (string-append "ideaSDK/core/"
                                                   (basename mainJar))))))))))

(define kotlin-0.6.1932-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.6.1364-bootstrap
   "0.6.1932"
   "0r6dz0frkvg035phi0dsp718gjy8sdmhpkn2h7s89c2a3qb72chr"
   '("patches/kotlin-0.6.786-sdk-139.patch"
     "patches/kotlin-0.6.1932-remove-ant-k2js.patch")
   #:set-native-inputs (lambda (inherited-inputs)
                         (modify-inputs inherited-inputs
                           (append intellij-jps-model-impl-139)))
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-before 'build 'copy-runtime-annotations
                       (lambda* _
                         (copy-recursively
                          "runtime/src/org/jetbrains/annotations"
                          "core/util.runtime/src/org/jetbrains")))
                     (add-before 'build 'remove-k2js
                       (lambda* _
                         (delete-file
                          "build-tools/ant/src/org/jetbrains/jet/buildtools/ant/Kotlin2JsCompilerTask.kt")))
                     (add-before 'build 'prepare-idea-jps-libs
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "ideaSDK/jps")
                         (symlink (string-append (assoc-ref inputs
                                                  "intellij-jps-model-impl")
                                   "/share/java/intellij-jps-model-impl.jar")
                                  "ideaSDK/jps/jps-model.jar")))))))

(define kotlin-0.6.2107-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.6.1932-bootstrap
   "0.6.2107"
   "1aav1hqzqscxi185adcdr4fc2anhfh1jrh77fnvgsrp8nxfv6h20"
   '("patches/kotlin-0.6.786-sdk-139.patch"
     "patches/kotlin-0.6.1932-remove-ant-k2js.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (delete 'copy-runtime-annotations)
                     (add-after 'remove-js-compiler 'remove-js-compiler-fixup-1
                       (lambda _
                         (mkdir-p "js/js.dart-ast/src")))
                     (add-before 'build 'add-noverify
                       ;; TODO: This should not be needed
                       (lambda _
                         (setenv "ANT_OPTS" "-noverify")))))))

(define kotlin-jdk-annotations-patched
  (package
    (name "kotlin-jdk-annotations")
    ;; This is the version from which the annotations are checked out. However, they are patched to match
    ;; Kotlin 0.6.2451+ stdlib
    (version "0.6.2338")
    (source
     (kotlin-source-by-tag version
      "0n61ayxcr75xjcl72227176chp100bndy2n95j5j18q5ksp61mq8"
      '("patches/kotlin-annotations-0.6.2338.patch")))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "kotlin-jdk-annotations.jar"
       #:jdk ,icedtea-7
       #:source-dir "empty-dir"
       #:tests? #f
       #:phases (modify-phases %standard-phases
                  (add-before 'build 'prepare-empty-dir
                    (lambda _
                      (mkdir-p "empty-dir")))
                  (add-before 'build 'add-xmls
                    (lambda _
                      (mkdir-p "empty-dir")
                      (mkdir-p "build/classes")
                      (copy-recursively "jdk-annotations" "build/classes"))))))
    (home-page "https://kotlinlang.org/")
    (synopsis
     "Kotlin programming language: External annotations for earlier compiler versions")
    (description
     "Kotlin required external nullability annotation jars until platform types were introduced.  This package provides external annotations necessary to compile Kotlin standard libraries for those earlier versions.")
    (license license:asl2.0)))

(define kotlin-0.6.2451-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.6.2107-bootstrap
   "0.6.2451"
   "180i65x3pd7l3xbbimrxzscaqqvn6h190amkmvjx3dxzfynw8l6b"
   '("patches/kotlin-0.6.786-sdk-139.patch"
     "patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch"
     "patches/kotlin-0.6.2451-sdk-139.patch")
   #:set-native-inputs (lambda (inherited-inputs)
                         (modify-inputs inherited-inputs
                           (append kotlin-jdk-annotations-patched)))
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-before 'build 'prepare-annotations-lib
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "dependencies/annotations")
                         (symlink (string-append (assoc-ref inputs
                                                  "kotlin-jdk-annotations")
                                   "/share/java/kotlin-jdk-annotations.jar")
                          "dependencies/annotations/kotlin-jdk-annotations.jar")))))))
(define kotlin-0.6.2516-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.6.2451-bootstrap "0.6.2516"
   "0phq1mnmv0xfrmyg6jia4aqknglbizfnyiwfm6fc714kv9vw7pfg"
   '("patches/kotlin-0.6.786-sdk-139.patch"
     "patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch"
     "patches/kotlin-0.6.2451-sdk-139.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (replace 'add-noverify
                       (lambda _
                         (setenv "ANT_OPTS" "-noverify -Xmx1536m")))))))
(define kotlin-0.7.333-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.6.2516-bootstrap "0.7.333"
   "12y7rxwy42j3g2lkjwl368glxaqa2iv4rjivbijp8jk70yknf4v6"
   '("patches/kotlin-0.6.786-sdk-139.patch"
     "patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch"
     "patches/kotlin-0.6.2451-sdk-139.patch"
     "patches/kotlin-0.7.333-asm.patch")))

(define kotlin-0.7.638-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.7.333-bootstrap
   "0.7.638"
   "16k9nsac5pdiqya0nb581m5xh6szc8z5xjm9imyw26c9x36q6igs"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (delete 'update-asm)))))
(define kotlin-0.7.1214-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.7.638-bootstrap "0.7.1214"
   "0k3wgai1972jr33bgq0si24xw2gjfpl0ssgsmj76f2jrwvkknx7w"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch")))
(define kotlin-0.8.84-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.7.1214-bootstrap "0.8.84"
   "0610mcyp16q5ykqpjpdnxvsx46h7f8dac7dphc7avgxzl7anb516"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch")))

(define kotlin-0.8.409-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.8.84-bootstrap "0.8.409"
   "0jlp73ka0iwmrblp9f32h3ckv1mx0cbg20cabk1j7vs47s1am0is"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")))
(define kotlin-0.8.418-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.8.409-bootstrap "0.8.418"
   "03rx9n2pcw0crxg4aa9wvgaprvl6yc9dxd12wc2phpq23d3r11ix"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")))
(define kotlin-0.8.422-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.8.418-bootstrap "0.8.422"
   "02n7vqjsqk371apnddi86ckdlpgvhxg8h2yra3g25fh818gagsys"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.6.2451-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")))

(define kotlin-0.8.1444-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.8.422-bootstrap "0.8.1444"
   "1a108mp6v073v86lpbjfj8lznpwfkbv5qd8czlpslbanzq4gwnxc"
   '("patches/kotlin-0.6.1932-remove-ant-k2js.patch"
     "patches/kotlin-0.8.1444-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")))

(define kotlin-0.9.21-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.8.1444-bootstrap
   "0.9.21"
   "0x9hsxaarpzc5fbbx19w738qhc6l72q78fw9lvwpfvgjal447lbk"
   '("patches/kotlin-0.9.21-remove-ant-k2js.patch"
     "patches/kotlin-0.8.1444-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (replace 'remove-k2js
                       (lambda* _
                         (delete-file
                          "build-tools/ant/src/org/jetbrains/jet/buildtools/ant/Kotlin2JsTask.kt")))))))
(define kotlin-0.9.738-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.9.21-bootstrap "0.9.738"
   "0mp0xp9x200mcap46dnkhk6mi8h5cp4f064hy50m5dz6aqn2jrzl"
   '("patches/kotlin-0.9.21-remove-ant-k2js.patch"
     "patches/kotlin-0.8.1444-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")))

(define kotlin-0.9.1204-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.9.738-bootstrap
   "0.9.1204"
   "0n2fijxznjd5w1kkw807pfvr0y5xs598xgvmxdr7b0xipnicwyww"
   '("patches/kotlin-0.9.21-remove-ant-k2js.patch"
     "patches/kotlin-0.8.1444-fix-class-path.patch"
     "patches/kotlin-0.8.409-asm.patch")
   #:set-native-inputs (lambda (inherited-inputs)
                         (modify-inputs inherited-inputs
                           (append kotlin-0.9.738-bootstrap)))))

(define kotlin-0.10.300-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.9.1204-bootstrap
   "0.10.300"
   "0xwi92lm1q09dj2nvd1i7315p7fdw2zzxmlgr5gckzm9g9rr8dnr"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.8.409-asm.patch")
   #:set-native-inputs (lambda (inherited-inputs)
                         (modify-inputs inherited-inputs
                           (replace "kotlin" kotlin-0.9.1204-bootstrap)))
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (replace 'remove-k2js
                       (lambda* _
                         (delete-file
                          "ant/src/org/jetbrains/kotlin/ant/Kotlin2JsTask.kt")))))))

(define kotlin-0.10.823-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.10.300-bootstrap
   "0.10.823"
   "0f8jd17sh1g9q7pzqg81cfxjyzfr1cxl55wixryjbqyi8m2cmr8w"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch")
   #:set-native-inputs (lambda (inherited-inputs)
                         (modify-inputs inherited-inputs
                           (delete "kotlin")))
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (replace 'remove-js-compiler-cli
                       (lambda _
                         (delete-file-recursively
                          "compiler/cli/src/org/jetbrains/kotlin/cli/js")))))
; TODO: Restore when disabling assertions
;    (add-before 'build 'remove-skip-filter
;      (lambda _
;        (substitute* "build.xml"
;          ;; This filter only makes sense for new javac2 task, that is not used here
;          (("<skip [^>]+/>")
;            ""))))
    ))

(define kotlin-0.10.1023-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.10.823-bootstrap
   "0.10.1023"
   "0xyw17vdh8h9jvfssb3wkf7vrxp3b3b43mw3yzsfbljnvlhzgvch"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch")
   #:set-native-inputs (lambda _
                         (list ant
                               ant-contrib
                               java-cli-parser
                               java-jline-2
                               java-guava-patched-20
                               java-javax-inject-java6
                               java-protobuf-api-2.5
                               intellij-annotations-141
                               intellij-compiler-javac2-141
                               intellij-core-kotlin-141
                               intellij-jps-model-impl-141
                               kotlin-jdk-annotations-patched))))

(define kotlin-0.10.1336-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.10.1023-bootstrap "0.10.1336"
   "0dsffzffanvgabyxs3sl8p7j8gpqbcazg84shbipb9i2p47n5a1c"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch")))

(define kotlin-0.10.1426-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.10.1336-bootstrap
   "0.10.1426"
   "02w1pn3rc3lzr090bxkpz4lvzynaybvxhh96q71s9f1s43jwcz1m"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-after 'prepare-dependencies 'prepare-protobuf-api
                       (lambda* (#:key inputs #:allow-other-keys)
                         ;; build.xml expects exact file names in dependencies directory
                         (mkdir-p "dependencies")
                         (symlink (string-append (assoc-ref inputs
                                                  "java-protobuf-api")
                                                 "/share/java/protobuf.jar")
                                  "dependencies/protobuf-2.5.0-lite.jar")))
                     (add-after 'prepare-dependencies 'prepare-idea-libs
                       (lambda* (#:key inputs #:allow-other-keys)
                         ;; build.xml expects exact file names in dependencies directory
                         (mkdir-p "ideaSDK/lib")
                         (symlink (string-append (assoc-ref inputs
                                                  "java-native-access-platform")
                                   "/share/java/jna-platform.jar")
                                  "ideaSDK/lib/jna-utils.jar")
                         (symlink (search-input-file inputs
                                                     (string-append
                                                      "/share/java/jakarta-oro-"
                                                      ,(package-version
                                                        java-jakarta-oro)
                                                      ".jar"))
                                  "ideaSDK/lib/oromatcher.jar")))
                     (add-after 'prepare-dependencies 'prepare-lib-inject
                       (lambda* (#:key inputs #:allow-other-keys)
                         ;; build.xml expects exact file names in dependencies directory
                         (mkdir-p "lib")
                         (symlink (search-input-file inputs ;TODO: how to refer to a version of the package in inputs?
                                                     ,(let ((p
                                                             java-javax-inject-java6))
                                                        (string-append
                                                         "/lib/m2/javax/inject/javax.inject/"
                                                         (package-version p)
                                                         "/javax.inject-"
                                                         (package-version p)
                                                         ".jar")))
                                  "lib/javax.inject.jar")))))))
(define kotlin-0.10.1464-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.10.1426-bootstrap "0.10.1464"
   "1nbi31whxqskqpcvlm3x5cv5294ily2b9lb8510dyhdf7v5vzpdc"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.11.153-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.10.1464-bootstrap "0.11.153"
   "0j1xmjy9wxmrs6rcfj158pg81q9pcj00r39scr5405y952v3wk1k"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))

(define kotlin-0.11.873-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.11.153-bootstrap "0.11.873"
   "15r3b5lfbdvyq9yx0gpfn5wfdsvvnwq239v7yjdynyir3lhn5m94"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.11.992-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.11.873-bootstrap "0.11.992"
   "0dq5i0r4i081gra6zw6sv5s0faxjv1nz7mg1fcfmhcnk1g3xyg7n"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.11.1014-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.11.992-bootstrap "0.11.1014"
   "1as62axvd7c0g3aagcq93y5026r5664rcwb3d39g1qyfg0z8y5wi"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.11.1201-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.11.1014-bootstrap "0.11.1201"
   "1nxx9l71zfwx5jf2w968xrg7n8l9lq9anvxm8nc5959xlgab4wrv"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.11.1393-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.11.1201-bootstrap "0.11.1393"
   "1lcfl1ka8mp16mrk0w3bwlb3g6ag7wvf9i8wpqczhrbmm65ngvaa"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))

(define kotlin-0.12.108-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.11.1393-bootstrap
   "0.12.108"
   "1qql2wn1zfnb7mrpwjpc8kaw1cp3aqmscs4dhanz4yf0zgl7k5wr"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-after 'prepare-dependencies 'prepare-jarjar-dependency
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "dependencies")
                         (symlink (string-append ,java-jarjar
                                                 "/share/java/jarjar-"
                                                 ,(package-version java-jarjar)
                                                 ".jar")
                                  "dependencies/jarjar.jar")))
                     (add-after 'prepare-idea-libs 'prepare-idea-lib-asm
                       (lambda* (#:key inputs #:allow-other-keys)
                         (mkdir-p "ideaSDK/lib")
                         (symlink (string-append ,java-jetbrains-asm-5
                                                 "/lib/m2/org/ow2/asm/asm/"
                                                 ,(package-version
                                                   java-jetbrains-asm-5)
                                                 "/asm-"
                                                 ,(package-version
                                                   java-jetbrains-asm-5)
                                                 ".jar")
                                  "ideaSDK/lib/asm-all.jar")))))))
(define kotlin-0.12.115-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.108-bootstrap "0.12.115"
   "04rzjllifbs731q4hdzldw27pq8lqm50w9k2nvl336apjpd1h64a"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.12.176-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.115-bootstrap "0.12.176"
   "0j2zi95q0ys36n9yjzv4h1hkjcy6v8ickjr19iypnm7337ljllw8"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))

(define kotlin-0.12.470-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.176-bootstrap
   "0.12.470"
   "1w8l0xjxhdsvz29l1jm6w6ddqmi6dnll2lvbv4qyh4nc1whhjk2r"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")
   #:set-jdk (lambda _
               icedtea-8) ;TODO: Try to move this to earlier packages
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (replace 'prepare-ant-lib
                       (lambda _
                         ;; build.xml expects exact file names in dependencies directory
                         (mkdir-p "dependencies/ant-1.8/lib")
                         (symlink (string-append ,ant "/lib/ant.jar")
                                  "dependencies/ant-1.8/lib/ant.jar")))))))

(define kotlin-0.12.1077-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.470-bootstrap
   "0.12.1077"
   "0002sbjalj8f25n974dxadb9ljf65i1bwybcbvr6vnzlya2ykjzb"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")
   #:set-native-inputs (lambda _
                         (list ant
                               ant-contrib
                               java-cli-parser
                               java-jline-2
                               java-guava-patched-20
                               java-javax-inject-java6
                               java-protobuf-api-2.5
                               intellij-annotations-143
                               intellij-compiler-javac2-143
                               intellij-core-kotlin-143
                               intellij-jps-model-impl-143
                               kotlin-jdk-annotations-patched))
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-before 'build 'prepare-jansi-libs
                       (lambda _
                         (mkdir-p "dependencies")
                         (symlink (string-append ,java-jansi-1
                                   "/lib/m2/org/fusesource/jansi/jansi/"
                                   ,(package-version java-jansi-1)
                                   "/jansi-"
                                   ,(package-version java-jansi-1)
                                   ".jar") "dependencies/jansi.jar")
                         (symlink (string-append ,java-jansi-native
                                   "/lib/m2/org/fusesource/jansi/jansi-native/"
                                   ,(package-version java-jansi-native)
                                   "/jansi-native-"
                                   ,(package-version java-jansi-native)
                                   ".jar") "dependencies/jansi-native.jar")))
                     (add-after 'prepare-idea-libs 'prepare-idea-libs-jna
                       (lambda _
                         ;; This version of Kotlin updated to a newer version of the jar which has a different file name, while the
                         ;; inherited phases already use that newer version under the old name.
                         (rename-file "ideaSDK/lib/jna-utils.jar"
                                      "ideaSDK/lib/jna-platform.jar")))))))
(define kotlin-0.12.1250-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.1077-bootstrap "0.12.1250"
   "0vangxm9sczxiqbgzlk7faxcm6mmg6ic8k95974j1ddzqkzl39nr"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.12.1306-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.1250-bootstrap "0.12.1306"
   "0sybc5dddzr0fh8rkz78qb27gmqxr9qp6zqs72dhbp9g6hp564ii"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.13.177-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.12.1306-bootstrap "0.13.177"
   "08qglhdb028ik67w2z3l09j9bsn7hf81dxcw5ydamkm2hznahwl4"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.13.791-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.13.177-bootstrap "0.13.791"
   "082h6hfxk4v01ccl2m5f8bqi3flh3ka320xpriizwqrywdkl00hj"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.13.899-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.13.791-bootstrap "0.13.899"
   "1wh6a9vvd6zskr31nqhc9nhqykrfqngv9r48y845cqh0mp2nqc6s"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.13.1118-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.13.899-bootstrap "0.13.1118"
   "0kw00hpalkpy98d0y4nlzrgwb6zbrn6glz6nlixjpkifc04241iz"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.13.1304-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.13.1118-bootstrap "0.13.1304"
   "0xny5qvxag32qz6i80szcbjrr696mq7hfcma5610c774gk8jvskw"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))

(define kotlin-0.14.209-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.13.1304-bootstrap
   "0.14.209"
   "0ilk79b74qdywls9hlc5yllwnvfx32bwiw573m5ykllrzd9lxwzl"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (delete 'fix-value-order)))))
;; TODO: Find the earliest version where it can be deleted
(define kotlin-0.14.398-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.14.209-bootstrap "0.14.398"
   "1w8nwjnfl9am1xljy2agwd9a8gzh200liap0pkbh5m42l5kb4129"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))
(define kotlin-0.15.8-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.14.398-bootstrap "0.15.8"
   "0ad7xq4c9qdj41nh180njyi5g8qf4cc8yglbi7v3gi6pg8aaxiqa"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch")))

(define kotlin-0.15.394-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.15.8-bootstrap
   "0.15.394"
   "1cra0acb52zq92r56svx2w8v62jhqm1xj3dy0lqzp1nxrbynnhn4"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-0.15.394-remove-rmi-k2js.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-after 'prepare-idea-libs 'prepare-idea-libs-native-platform
                       (lambda _
                         (symlink (string-append ,java-native-platform
                                   "/share/java/native-platform.jar")
                                  "dependencies/native-platform-uberjar.jar")))))))
(define kotlin-0.15.541-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.15.394-bootstrap "0.15.541"
   "0mpmq0x8zhfalhl994d95s710yskj071zvw0i72269f1a6h8w5va"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-0.15.394-remove-rmi-k2js.patch")))
(define kotlin-0.15.604-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.15.541-bootstrap "0.15.604"
   "15k8gf3rw82z3h7n88r72pdwma3d4zccbzzssc2255y9yszinqdh"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-0.15.394-remove-rmi-k2js.patch")))
(define kotlin-0.15.723-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.15.604-bootstrap "0.15.723"
   "103nav8fgmcq398sgkyf01nhbspiwa3q39m4j1hsgm183czw70b6"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-0.15.394-remove-rmi-k2js.patch")))
(define kotlin-1.0.0-beta-2055-bootstrap
  (package-by-inheriting-kotlin-package kotlin-0.15.723-bootstrap
   "1.0.0-beta-2055" "1ls5zv0wfqjl6qvd73rhxn4jmcni6w40kivmnqnz8awy53gis1gb"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-0.15.394-remove-rmi-k2js.patch")))
(define kotlin-1.0.0-beta-3070-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-beta-2055-bootstrap
   "1.0.0-beta-3070" "03vy6wdn6gvslzlsfb956fsp4k1i1jnmb6b31pqkiwbvhnvnsxfz"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-0.15.394-remove-rmi-k2js.patch")))
(define kotlin-1.0.0-beta-4091-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-beta-3070-bootstrap
   "1.0.0-beta-4091" "0zjfa52mhihv10j75yrk1qhx4w0lnajg4pjpzyvq8blc09p60wr5"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")))

(define kotlin-1.0.0-beta-5010-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-beta-4091-bootstrap
   "1.0.0-beta-5010"
   "1sm5jdkrpq3vkqhhj6cfyipzc0ibjhlcnks1kf3s1k53ijadsnn8"
   '("patches/kotlin-0.10.300-remove-ant-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")
   #:set-phases (lambda (inherited-phases)
                  `(modify-phases ,inherited-phases
                     (add-after 'prepare-idea-libs 'prepare-idea-libs-junit
                       (lambda _
                         (symlink (string-append ,java-junit
                                                 "/lib/m2/junit/junit/"
                                                 ,(package-version java-junit)
                                                 "/junit-"
                                                 ,(package-version java-junit)
                                                 ".jar")
                                  "libraries/lib/junit-4.11.jar")))))))

(define kotlin-1.0.0-beta-5604-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-beta-5010-bootstrap
   "1.0.0-beta-5604" "0i1cnwfw2y34pwv96fvcdrdv29p1q5yf1sby98cyga434jxakjjn"
   '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")))
(define kotlin-1.0.0-dev-162-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-beta-5604-bootstrap
   "1.0.0-dev-162" "1nhy6rpx4ksymimpl4dhc2dxr7fn2hwib56ddqrgczjaym29svyv"
   '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")))
(define kotlin-1.0.0-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-dev-162-bootstrap
   "1.0.0" "0api7v7z38scg588w6vn6a2xq625rq1a8p5k9jq9xqh4vv72xpz4"
   '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")))
(define kotlin-1.0.3-dev-184-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.0-bootstrap
   "1.0.3-dev-184" "0kakhhv6y0k6m9r17f3kqlm0jqag5ircq13xv88l0924qri6mr9x"
   '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")))
(define kotlin-1.0.3-dev-371-booststrap
  (package-by-inheriting-kotlin-package kotlin-1.0.3-dev-184-bootstrap
    "1.0.3-dev-371" "03n0dspzd96f01wymf6crd0js3iy8ildvz4h6yng3vmy1s33f7np"
   '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
     "patches/kotlin-0.10.823-asm.patch"
     "patches/kotlin-0.10.1426-pack-jar.patch"
     "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch")))

(define kotlin-1.1.0-dev-1023-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.0.3-dev-371-booststrap
    "1.1.0-dev-1023" "1d2c4pa8p1wvyd5ibhgg2wfyjlbg7jzfq40a1v2ry07y9p21ljdi"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.823-asm.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-1023-jdom.patch")
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,inherited-phases
                      (add-after 'prepare-dependencies 'prepare-dependencies-cli-parser-fixup
                        (lambda _
                          (rename-file
                            "dependencies/cli-parser-1.1.1.jar"
                            "dependencies/cli-parser-1.1.2.jar")))))))

(define kotlin-1.1.0-dev-2022-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-1023-bootstrap
    "1.1.0-dev-2022" "0dmx5vk6cw85mgqb0rahsw9nwmazw5kpqvx5hg665m5282paqgbk"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-2022-jdom.patch")
    #:set-native-inputs (lambda (inherited-inputs)
                          (modify-inputs inherited-inputs
                            (replace "java-protobuf-api" java-protobuf-api-2-kotlin)))
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,inherited-phases
                      (delete 'prepare-protobuf-lib)
                      (replace 'prepare-protobuf-api ;; TODO: merge with 'prepare-protobuf-lib
                        (lambda* (#:key inputs #:allow-other-keys)
                          ;; build.xml expects exact file names in dependencies directory
                          (mkdir-p "dependencies")
                          (for-each
                            (lambda (p)
                              (symlink (string-append (assoc-ref inputs
                                                        "java-protobuf-api")
                                         "/share/java/protobuf.jar")
                                p))
                            (list
                              "dependencies/protobuf-2.6.1.jar"
                              "dependencies/protobuf-2.6.1-lite.jar"))))))))
(define kotlin-1.1.0-dev-2830-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-2022-bootstrap
    "1.1.0-dev-2830" "0wbiv0y7fd0nsjc46g6xds1bkksm32k604m0130xh53xlk3nvd7x"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-2022-jdom.patch"
       )))

(define kotlin-1.1.0-dev-3204-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-2830-bootstrap
    "1.1.0-dev-3204" "0d2vvdlf9afyryc4n8fnnjjhr4snhhicjsxxjb124wnjfdgn2ndr"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-2022-jdom.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch")
    #:set-native-inputs (lambda _
                          (list ant
                                ant-contrib
                                java-cli-parser
                                java-jline-2
                                java-guava-patched-20
                                java-javax-inject-java6
                                java-protobuf-api-2-kotlin
                                intellij-annotations-172
                                intellij-compiler-javac2-172
                                intellij-core-kotlin-172
                                intellij-jps-model-impl-172
                                kotlin-jdk-annotations-patched))
    ))
(define kotlin-1.1.0-dev-3868-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-3204-bootstrap
    "1.1.0-dev-3868" "1456n46d8vg26ly3szpgifmpqx9dqc0d6i245gknxnwmsh90hsd4"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-2022-jdom.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch")))
(define kotlin-1.1.0-dev-4287-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-3868-bootstrap
    "1.1.0-dev-4287" "1l1qkw1l09k4y095p8dc2xggbk7qh6a07na82drv304xkzd5gkaw"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch")))
(define kotlin-1.1.0-dev-5008-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-4287-bootstrap
    "1.1.0-dev-5008" "18473lwj09qrz3dxqz43aj0hgs57p79i8bac9x7jhpa63h0gsdlf"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.0.0-beta-4091-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch")))

(define kotlin-1.1.0-dev-5623-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-5008-bootstrap
    "1.1.0-dev-5623" "1hcl46jkz3pn7d6402f2bjdz79srf3xyinjk289asn3ij8i18lfc"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
       "patches/kotlin-1.1.0-dev-5623-remove-k2js.patch")))
(define kotlin-1.1.0-dev-5815-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-5623-bootstrap
    "1.1.0-dev-5815" "0w68ravjn3n6a2jrmwpmn59l9mg7b1f7bgkbgxj61p62s7j8iz37"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
       "patches/kotlin-1.1.0-dev-5623-remove-k2js.patch")))

(define kotlin-1.1.0-dev-6445-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-5815-bootstrap
    "1.1.0-dev-6445" "0k7znkgmbifjbhn6vs6avqbn9w62s6d8jfcclab6yc8gsgzj8965"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
       "patches/kotlin-1.1.0-dev-5623-remove-k2js.patch"
       "patches/kotlin-1.1.0-dev-6445-remove-k2js-2.patch")))

(define kotlin-1.1.2-dev-141-bootstrap
  (package-by-inheriting-kotlin-package kotlin-1.1.0-dev-6445-bootstrap
    "1.1.2-dev-141" "0s5kk65dl3zchdywsp6bpc8z1xcxwhhxi07bicc4rp6fs7sqx9s7"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
       "patches/kotlin-1.1.0-dev-5623-remove-k2js.patch"
       "patches/kotlin-1.1.2-dev-141-remove-k2js-2.patch"
       "patches/kotlin-1.1.2-dev-141-remove-proguard.patch"
       "patches/kotlin-1.1.2-dev-141-sdk172-2.patch")))

(define kotlin-1.1.2-eap-44-bootstrap
  (release-package-by-inheriting-kotlin-package kotlin-1.1.2-dev-141-bootstrap
    "1.1.2-eap-44" "0lfq6zh80wqzpmaicnwcj4vk4q9h1by0vlm1hzzg6qgj4f3kll2m"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.1.2-eap-44-pack-jar-2.patch" ; TODO: remove this patch
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
       "patches/kotlin-1.1.2-eap-44-remove-k2js.patch"
       "patches/kotlin-1.1.2-dev-141-remove-k2js-2.patch"
       "patches/kotlin-1.1.2-dev-141-remove-proguard.patch")
    #:set-native-inputs (lambda (inherited-inputs)
                          (modify-inputs inherited-inputs
                            (append java-xpp3))) ; TODO: why this dependency is needed?
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,inherited-phases
                      (add-after 'prepare-idea-core-libs 'prepare-idea-core-libs-2
                        (lambda* (#:key inputs #:allow-other-keys)
                          (for-each (lambda (p)
                                      (let* ((allJars (find-files (assoc-ref
                                                                    inputs p)
                                                        ;; Exclude javadoc and other variants
                                                        "(^[^[:digit:]]+|[[:digit:]]|4j|api)\\.jar$"))
                                              (mainJar (if (= 1
                                                             (length allJars))
                                                         (car allJars)
                                                         (throw 'no-or-multiple-jars-found
                                                           p))))

                                        (symlink mainJar
                                          (string-append "ideaSDK/core/"
                                            (basename mainJar)))))
                            (list "java-jdom"
                                  "java-iq80-snappy"
                                  "java-xpp3"
                                  "java-xstream"
                              ))
                          (symlink (string-append (assoc-ref inputs
                                                    "java-native-access")
                                     "/share/java/jna-min.jar")
                            "ideaSDK/core/jna.jar"))
                      )))))

(define kotlin-1.1.2-5-bootstrap
  (release-package-by-inheriting-kotlin-package kotlin-1.1.2-eap-44-bootstrap
    "1.1.2-5" "0lrq7bwds0iaczvs7p3xijlycdcfqgh11sb09b88pl04hwfjx48b"
    '("patches/kotlin-1.0.0-beta-5604-remove-k2js.patch"
       "patches/kotlin-0.10.1426-pack-jar.patch"
       "patches/kotlin-1.1.2-eap-44-pack-jar-2.patch" ; TODO: remove this patch
       "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
       "patches/kotlin-1.1.2-eap-44-remove-k2js.patch"
       "patches/kotlin-1.1.2-dev-141-remove-k2js-2.patch"
       "patches/kotlin-1.1.2-dev-141-remove-proguard.patch")
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,inherited-phases
                      (add-before 'build 'set-jdk-variables
                        (lambda _
                          (setenv "JDK_16" ,(gexp-input icedtea-7 "jdk"))))
                      (delete 'remove-js-compiler)))))

(define java-checkerframework-qual
  (package
    (name "java-checkerframework-qual")
    (version "3.49.0")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/typetools/checker-framework.git")
               (commit (string-append "checker-framework-" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "0nxmvljs4wn2pacxy13ilglahzpwr2wvr0v322y7aszxb5k39jqp"))
        (modules '((guix build utils)))
        (snippet `(begin
                    (use-modules (ice-9 ftw)
                      (ice-9 regex))
                    (for-each (lambda (f)
                                (delete-file-recursively f))
                      (filter (lambda (n)
                                (not (regexp-match? (string-match
                                                      "^(\\.+|checker-qual)$" n))))
                        (scandir ".")))))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "checker-qual.jar"
        #:source-dir "checker-qual/src/main/java"
        #:tests? #f
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'remove-module-info
                     (lambda _
                       (delete-file "checker-qual/src/main/java/module-info.java")))
                   (add-before 'install 'create-pom
                     (generate-pom.xml "pom.xml" "org.checkerframework" "checker-qual" ,version))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://checkerframework.org/")
    (synopsis "Annotations for pluggable type-checking for Java")
    (description "The Checker Framework enhances Java's type system to make it more powerful and useful. This lets software developers detect and prevent errors in their Java programs. The Checker Framework includes compiler plug-ins (\"checkers\") that find bugs or verify their absence. It also permits you to write your own compiler plug-ins. This package provides annotations.")
    (license license:expat)))

(define java-jspecify
  (package
    (name "java-jspecify")
    (version "1.0.0")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/jspecify/jspecify.git")
               (commit (string-append "v" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "1vrn2r5dl8sqny7zhaqsg6qm8yyd3rjl2fn3g168i5dxd5l521as"))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "jspecify.jar"
        #:jdk ,openjdk ; required for J9+ specific annotations
        #:source-dir "src/main/java"
        #:make-flags (list "-Dant.build.javac.source=1.8" "-Dant.build.javac.target=1.8")
        #:tests? #f ;tests depend on JUnit 5 which is not packaged in Guix
        #:phases (modify-phases %standard-phases
                    (add-before 'build 'remove-j9 ; TODO: How to include these sources properly?
                      (lambda _
                        (delete-file
                          "src/java9/java/module-info.java")))
                   (add-before 'build 'remove-gradle-jars
                      (lambda _
                        (delete-file-recursively "gradle")))
                   (add-before 'install 'create-pom
                     (generate-pom.xml "pom.xml" "org.jspecify" "jspecify" ,version))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://jspecify.dev/")
    (synopsis "Standard Annotations for Java Static Analysis")
    (description "An artifact of well-specified annotations to power static analysis checks and JVM language interop..")
    (license license:asl2.0)))

; TODO: Implement all Auto packages with maven-build-system
(define java-auto-common
  (package
    (name "java-auto-common")
    (version "1.2.1")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/google/auto.git")
               (commit (string-append "auto-common-" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "1274ywaspp3glhzndkamlf83lwdxj29lyc878f23s2zp0s95znj1"))))
    (build-system ant-build-system)
    (inputs (list java-checkerframework-qual))
    (propagated-inputs
      (list java-guava java-poet))
    (arguments
      `(#:jar-name "common.jar"
         #:source-dir "common/src/main/java"
         #:tests? #f ; TODO
         #:phases (modify-phases %standard-phases
                    (replace 'install
                      (install-from-pom "common/pom.xml")))))
    (home-page "https://github.com/google/auto/")
    (synopsis "Collection of source code generators for Java, helper utilities")
    (description "Common utilities for creating Google Auto annotation processors")
    (license license:asl2.0)))

(define java-auto-service-parent
  (package
    (inherit java-auto-common)
    (name "java-auto-service-parent")
    (version "1.1.1")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/google/auto.git")
               (commit (string-append "auto-service-" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "1ds7ik2nqsz6kin7bzj0gy268wv60whs2jiinm5v84ggxpb7igxn"))))
    (inputs '())
    (propagated-inputs '())
    (arguments
      `(#:tests? #f ; No tests in the annotations package
        #:phases (modify-phases %standard-phases
                   (delete 'configure)
                   (delete 'build)
                   (replace 'install
                     (install-pom-file "service/pom.xml")))))
    (home-page "https://github.com/google/auto/tree/main/service")
    (synopsis "Parent POM for AutoService")))

(define java-auto-service-annotations
  (package
    (inherit java-auto-service-parent)
    (name "java-auto-service-annotations")
    (inputs '())
    (propagated-inputs (list java-auto-service-parent))
    (arguments
      `(#:jar-name "auto-service-annotations.jar"
        #:source-dir "service/annotations/src/main/java"
        #:tests? #f ; No tests in the annotations package
        #:make-flags (list "-Dant.build.javac.target=1.8")
         #:phases (modify-phases %standard-phases
                       (replace 'install
                         (install-from-pom "service/annotations/pom.xml")))))
    (home-page "https://github.com/google/auto/tree/main/service")
    (synopsis "A configuration/metadata generator for java.util.ServiceLoader-style service providers, annotations")
    (description "AutoService generates this metadata for the developer, for any class annotated with @AutoService, avoiding typos, providing resistance to errors from refactoring, etc. This package provides annotations.")))

(define java-auto-service-processor
  (package
    (inherit java-auto-service-parent)
    (name "java-auto-service-processor")
    (inputs (list java-jspecify))
    (propagated-inputs
      (list java-auto-common java-auto-service-annotations java-guava java-poet))
    (arguments
      `(#:jar-name "auto-service.jar"
        #:source-dir "service/processor/src/main/java"
        #:make-flags (list "-Dant.build.javac.target=1.8")
        #:tests? #f ; TODO
        #:phases ,#~(modify-phases %standard-phases
                       (add-after 'build 'add-resources
                         (lambda _
                           (copy-recursively "service/processor/src/main/resources"
                             "build/classes")
                           (invoke "ant" "jar")))
                       (replace 'install
                         (install-from-pom "service/processor/pom.xml")))))
    (home-page "https://github.com/google/auto/tree/main/service")
    (synopsis "A configuration/metadata generator for java.util.ServiceLoader-style service providers")
    (description "AutoService generates this metadata for the developer, for any class annotated with @AutoService, avoiding typos, providing resistance to errors from refactoring, etc.")))

(define java-gradle-incap
  (package
    (name "java-gradle-incap")
    (version "1.0.0")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/tbroyer/gradle-incap-helper.git")
               (commit (string-append "v" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "17kbbl2w1glddvdvz6bk113figms4qj5pvh00kcrcbw66wnj40s6"))))
    (build-system ant-build-system)
    (native-inputs (list java-auto-service-processor))
    (arguments
      `(#:jar-name "incap.jar"
        #:source-dir "prepared"
        #:tests? #f ; TODO
        #:phases (modify-phases %standard-phases
                      (add-before 'build 'prepare-resources
                        (lambda _
                          (copy-recursively "processor/src/main/resources" "classes")))
                      (add-before 'build 'prepare-sources
                        (lambda _
                          (copy-recursively "lib/src/main/java" "prepared")
                          (copy-recursively "processor/src/main/java" "prepared")))
                      (add-before 'install 'create-pom
                        (generate-pom.xml "pom.xml" "net.ltgt.gradle.incap" "incap" ,version))
                      (replace 'install
                        (install-from-pom "pom.xml")))))
    (home-page "https://github.com/tbroyer/gradle-incap-helper")
    (synopsis "Helper library and annotation processor for building incremental annotation processors")
    (description "This library and annotation processor helps you generate the META-INF descriptor, and return the appropriate value from your processor's getSupportedOptions() if it's dynamic.")
    (license license:asl2.0)))

(define java-escapevelocity
  (package
    (name "java-escapevelocity")
    (version "1.1")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/google/escapevelocity.git")
               (commit (string-append "escapevelocity-" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "1svgwhnnd6cq18xs699a2z6n4hxczbi25jc8srpszc7582cwv829"))))
    (build-system ant-build-system)
    (native-inputs (list java-auto-service-processor))
    (arguments
      `(#:jar-name "escape-velocity.jar"
        #:source-dir "src/main"
        #:tests? #f ; Tests depend on Apache Velocity which is a huge complex project
        #:phases (modify-phases %standard-phases
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/google/escapevelocity")
    (synopsis "A subset reimplementation of Apache Velocity with a much simpler API")
    (description "EscapeVelocity is a templating engine that can be used from Java. It is a reimplementation of a subset of functionality from Apache Velocity. EscapeVelocity has no facilities for HTML escaping and it is not appropriate for producing HTML output that might include portions of untrusted input.")
    (license license:asl2.0)))

(define java-asm-9-mavenized
  (package
    (inherit java-asm-9)
    (name "java-asm-9-mavenized")
    (arguments
      `(#:phases
         (modify-phases %standard-phases
           (add-before 'install 'create-pom
               (generate-pom.xml "pom.xml" "org.ow2.asm" "asm" ,(package-version java-asm-9)))
           (replace 'install
               (install-from-pom "pom.xml")))
        ,@(package-arguments java-asm-9)))))
(define-public java-truth
  (package
    (name "java-truth")
    (version "1.4.4")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/google/truth.git")
               (commit (string-append "v" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "13fmzmsmkjdxxrmm0xvlzj5kmvwdgalx4hnqc7wqjkhhxdgxdvch"))
        (patches '("patches/java-truth.patch"))))
    (native-inputs
      (list java-auto-value java-error-prone-annotations java-guava-testlib java-jspecify java-protobuf-api
            maven-parent-pom-34))
    (propagated-inputs (list java-guava))
    (build-system maven-build-system)
    (arguments
      `(#:exclude (("kr.motd.maven" . ("os-maven-plugin"))
                   ("org.codehaus.mojo" . ("build-helper-maven-plugin"))
                   ("org.xolstice.maven.plugins" . ("protobuf-maven-plugin"))
                   ("org.apache.maven.plugins" . ("maven-antrun-plugin" "maven-javadoc-plugin")))
        #:phases ,#~(modify-phases %standard-phases
                      (add-after 'unpack 'remove-modules ;; Delete extensions for not packaged artifacts
                        (lambda _
                          (delete-file-recursively "extensions/liteproto")
                          (delete-file-recursively "extensions/proto") ; depends on liteproto extension
                          (delete-file-recursively "extensions/re2j")))
                      (add-after 'unpack 'patch-poms
                               (lambda _
                                 (substitute* (find-files "." "pom\\.xml$")
                                   (("><") "> <")))) ; Workaround maven-build-system failures on multiple nodes in a single line
                      (add-before 'build 'remove-tests ; TODO restore tests
                        (lambda _
                          (delete-file-recursively "core/src/test")))
                      (add-before 'build 'patch-annotations
                        (lambda _
                          (substitute* (find-files "." "\\.java$")
                            (("import com.google.j2objc.annotations.J2ObjCIncompatible;") "")
                            (("@J2ObjCIncompatible(\\([^)]+\\))?") "")))))))
    (home-page "https://truth.dev/")
    (synopsis "Fluent assertions for Java and Android")
    (description "Truth makes your test assertions and failure messages more readable. Similar to AssertJ, it natively supports many JDK and Guava types, and it is extensible to others.")
    (license license:asl2.0)))

(define java-poet ; TODO: break cyclic dependency on Truth
  (package
    (name "java-poet")
    (version "1.13.0")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/square/javapoet.git")
               (commit (string-append "javapoet-" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "1q4faw7mpzgjw8lfs39qs36n8i2a5drg3r89wn0xb2s569jvqg9y"))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "javapoet.jar"
        #:source-dir "src/main/java"
        #:tests? #f ;tests depend on Google Truch, which depends on this package
        #:phases (modify-phases %standard-phases
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/square/javapoet")
    (synopsis "A Java API for generating .java source files")
    (description "Source file generation can be useful when doing things such as annotation processing or interacting with metadata files (e.g., database schemas, protocol formats). By generating code, you eliminate the need to write boilerplate while also keeping a single source of truth for the metadata.")
    (license license:asl2.0)))

(define plexus-parent-pom-15
  (package
    (inherit plexus-parent-pom-8)
    (version "15")
    (source (origin
      (inherit (package-source plexus-parent-pom-8))
      (uri (git-reference
             (url "https://github.com/codehaus-plexus/plexus-pom")
             (commit (string-append "plexus-" version))))
      (file-name (git-file-name (package-name plexus-parent-pom-8) version))
      (sha256 (base32 "0rjbfy7qpvxa75ak3cx6vgd0agpbgdkc95jsbk3qhm9n0nisylh1"))
      (patches '("patches/maven-plexus-parent-pom-15-remove-junit.patch" "patches/maven-plexus-parent-pom-15-remove-plugins.patch"))))
    (propagated-inputs '())
    (arguments
      (substitute-keyword-arguments (package-arguments plexus-parent-pom-8)
        ((#:phases phases)
          `(modify-phases ,phases
             (add-before 'install 'patch-version
               (lambda _
                 (substitute* "pom.xml"
                   (("3.11.0") ,(package-version maven-compiler-plugin))
                   (("3.4.1") ,(package-version maven-enforcer-plugin))
                   (("3.3.0") ,(package-version maven-jar-plugin))
                   (("3.1.1") ,(package-version maven-install-plugin))
                   (("3.3.1") ,(package-version maven-resources-plugin))
                   (("3.1.2") ,(package-version maven-surefire-plugin)))))))))))

(define maven-dependency-tree-fixed
  (package
    (inherit maven-dependency-tree)
    (native-inputs (modify-inputs (package-native-inputs maven-dependency-tree)
                     (append java-plexus-component-metadata)))
    (arguments
      (substitute-keyword-arguments (package-arguments maven-dependency-tree)
        ((#:phases phases)
          `(modify-phases ,phases
             (add-after 'build 'add-metadata
               (lambda _
                 (invoke "java" "-cp" (string-append (getenv "CLASSPATH") ":build/classes")
                   "org.codehaus.plexus.metadata.PlexusMetadataGeneratorCli"
                   "--source" "src/main/java"
                   "--output" "build/classes/META-INF/plexus/components.xml"
                   "--classes" "build/classes"
                   "--descriptors" "build/classes/META-INF")
                 (invoke "ant" "jar")))))))))

(define maven-codehaus-parent-4
  (package
    (name "maven-codehaus-parent")
    (version "4")
    (source (origin
              (method url-fetch)
              (uri (string-append
                     "https://repo1.maven.org/maven2/org/codehaus/codehaus-parent/" version
                     "/codehaus-parent-" version ".pom"))
              (sha256 (base32 "1pqlw2ilzagcl5ahq9dv60cxw59yrvrwf9q6z0679qf2x1yj71vb"))))
    (build-system ant-build-system)
    (arguments
      (list
        #:tests? #f
        #:phases
        #~(modify-phases %standard-phases
            (delete 'unpack)
            (delete 'configure)
            (delete 'build)
            (replace 'install
              (install-pom-file #$(package-source this-package))))))
    (home-page "https://github.com/sonatype/oss-parents")
    (synopsis "Codehaus parent POM")
    (description "Parent pom for Codehaus projects")
    (license license:asl2.0)))
(define maven-mojohaus-parent-pom-30
  (package
    (name "maven-mojohaus-parent-pom")
    (version "30")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                     (url "https://github.com/mojohaus/mojo-parent")
                     (commit (string-append "mojo-parent-" version))))
              (file-name (git-file-name name version))
              (sha256
                (base32 "1dfi1cydhpsd53d8jqqssrwf7zicgdasma9axripw103964zpadk"))
              (patches '(
                         "patches/maven-mojohaus-parent-pom-30-remove-plugins.patch"))))
    (native-inputs (list maven-enforcer-plugin))
    (propagated-inputs (list maven-codehaus-parent-4))
    (build-system maven-build-system)
    (arguments `(#:exclude (("org.codehaus.mojo" . ("cobertura-maven-plugin"))
                            ("org.apache.maven.wagon" . ("wagon-webdav-jackrabbit")))
                 #:phases (modify-phases %standard-phases
                            (add-after 'configure 'fix-maven-dependency-tree-bug
                              (lambda _
                                (delete-file-recursively "build-home/.m2/repository/org/apache/maven/shared/maven-dependency-tree/3.1.0")
                                (symlink
                                  (string-append ,maven-dependency-tree-fixed "/lib/m2/./org/apache/maven/shared/maven-dependency-tree/3.1.0")
                                  "build-home/.m2/repository/org/apache/maven/shared/maven-dependency-tree/3.1.0"))))))
    (home-page "https://www.mojohaus.org/mojo-parent/")
    (synopsis "Parent pom for all MojoHaus Maven plugins and components")
    (description "Parent pom for all MojoHaus Maven plugins and components")
    (license license:asl2.0)))
;(define maven-mojohaus-parent-pom-74
;  (package
;    (name "maven-mojohaus-parent-pom")
;    (version "74")
;    (source (origin
;              (method git-fetch)
;              (uri (git-reference
;                     (url "https://github.com/mojohaus/mojo-parent")
;                     (commit (string-append "mojo-parent-" version))))
;              (file-name (git-file-name name version))
;              (sha256
;                (base32 "1dfi1cydhpsd53d8jqqssrwf7zicgdasma9axripw103964zpaaa"))
;              (patches '("patches/maven-mojohaus-parent-pom-74-enforcer-rules.patch"
;                         "patches/maven-mojohaus-parent-pom-74-remove-junit.patch"
;                         "patches/maven-mojohaus-parent-pom-74-remove-plugins.patch"))))
;    (native-inputs (list maven-enforcer-plugin))
;    (build-system maven-build-system)
;    (arguments `(#:jdk ,openjdk11
;                 #:phases (modify-phases %standard-phases
;                            (add-after 'configure 'fix-maven-dependency-tree-bug
;                              (lambda _
;                                (delete-file-recursively "build-home/.m2/repository/org/apache/maven/shared/maven-dependency-tree/3.1.0")
;                                (symlink
;                                  (string-append ,maven-dependency-tree-fixed "/lib/m2/./org/apache/maven/shared/maven-dependency-tree/3.1.0")
;                                  "build-home/.m2/repository/org/apache/maven/shared/maven-dependency-tree/3.1.0"))))))
;    (home-page "https://www.mojohaus.org/mojo-parent/")
;    (synopsis "Parent pom for all MojoHaus Maven plugins and components")
;    (description "Parent pom for all MojoHaus Maven plugins and components")
;    (license license:asl2.0)))
;
; TODO (define maven-extra-enforcer-rules
;  (package
;    (name "maven-extra-enforcer-rules")
;    (version "1.7.0")
;    (source (origin
;              (method git-fetch)
;              (uri (git-reference
;                     (url "https://github.com/mojohaus/extra-enforcer-rules")
;                     (commit version)))
;              (file-name (git-file-name name version))
;              (sha256
;                (base32 "1mqpvwwq374jz3ckfkx20xi5zniv9isr55xdw64ly8wgywl24l33"))
;              (patches '("patches/maven-extra-enforcer-rules-remove-plugins.patch"))))
;    (inputs (list maven-mojohaus-parent-pom-74))
;    (native-inputs (list maven-enforcer-plugin maven-sisu-plugin))
;    (build-system maven-build-system)
;    (arguments `(#:exclude (("org.mockito" . ("mockito-core")))
;                 #:tests? #f ; tests depend on Mockito 4 which is not packaged in Guix
;                 #:jdk ,openjdk11
;                 #:phases (modify-phases %standard-phases
;                            (add-before 'configure 'patch-dependencies
;                              (lambda _
;                                (substitute* "pom.xml" ; #:exclude doesn't work for these dependencies
;                                  (("org.mockito") "junit")
;                                  (("mockito-core") "junit"))))
;                            (add-after 'configure 'fix-maven-dependency-tree-bug
;                              (lambda _
;                                (delete-file-recursively "build-home/.m2/repository/org/apache/maven/shared/maven-dependency-tree/3.1.0")
;                                (symlink
;                                  (string-append ,maven-dependency-tree-fixed "/lib/m2/./org/apache/maven/shared/maven-dependency-tree/3.1.0")
;                                  "build-home/.m2/repository/org/apache/maven/shared/maven-dependency-tree/3.1.0"))))))
;    (home-page "https://www.mojohaus.org/extra-enforcer-rules/")
;    (synopsis "Extra rules for Maven Enforcer Plugin")
;    (description "Apache's Maven Enforcer Plugin is used to apply and enforce rules on your Maven projects.
;It ships with a set of standard rules. This project provides extra rules which are not part of the standard rule set:
;banDuplicateClasses - verifies that there are no duplicate classes in the dependencies.
;requirePropertyDiverges - verifies that a property in a child project diverges from one given in another project.
;requireDeveloperRoles - verifies that certain roles are represented by at least one developer.
;requireContributorRoles - verifies that certain roles are repesented by at least one contributor.
;enforceBytecodeVersion - verifies that there are no classes in dependencies having bytecode versions higher than specified.
;banCircularDependencies - verifies that there are no circular dependencies in the project.
;requireEncoding - verifies that source files have a required encoding.")
;    (license license:asl2.0)))

(define maven-build-helper-plugin
  (package
    (name "maven-build-helper-plugin")
    (version "1.8")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                     (url "https://github.com/mojohaus/build-helper-maven-plugin")
                     (commit (string-append "build-helper-maven-plugin-" version))))
              (file-name (git-file-name name version))
              (sha256
                (base32 "0qfsrk0ma9h9b8yhw6f8h4wra7lslrzfjwbh6iggis0511p6kjba"))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (propagated-inputs (list java-bsh maven-3.0-compat maven-3.0-core maven-3.0-model maven-plugin-annotations
                             maven-3.0-plugin-api maven-mojohaus-parent-pom-30))
    (arguments
      `(#:jar-name "build-helper-maven-plugin.jar"
        #:phases (modify-phases %standard-phases
                   (add-after 'unpack 'patch-pom
                     (lambda _
                       (substitute* "pom.xml"
                         (("org.beanshell") "org.apache-extras.beanshell")
                         (("maven-project") "maven-core"))))
                   (add-before 'build 'generate-plugin.xml
                     (generate-plugin.xml "pom.xml"
                       "build-helper"
                       "src/main/java/org/codehaus/mojo/buildhelper"
                       (list
                         (list "AbstractDefinePropertyMojo.java" "MavenVersionMojo.java")
                         (list "AbstractDefinePropertyMojo.java" "RegexPropertyMojo.java")
                         (list "RemoveLocalArtifactMojo.java")
                         (list "AbstractAddResourceMojo.java" "AddTestResourceMojo.java")
                         (list "AbstractAddResourceMojo.java" "AddResourceMojo.java")
                         (list "AbstractDefinePropertyMojo.java" "ReleasedVersionMojo.java")
                         (list "AddSourceMojo.java")
                         (list "AbstractDefinePropertyMojo.java" "LocalIpMojo.java")
                         (list "ReserveListenerPortMojo.java")
; TODO                         (list "AttachArtifactMojo.java")
                         (list "AbstractDefinePropertyMojo.java" "TimestampPropertyMojo.java")
                         (list "AbstractDefinePropertyMojo.java" "BeanshellPropertyMojo.java")
                         (list "AddTestSourceMojo.java")
                         (list "AbstractDefinePropertyMojo.java" "ParseVersionMojo.java")
                       )))
                   (replace 'install (install-from-pom "pom.xml")))))
    (home-page "https://www.mojohaus.org/build-helper-maven-plugin/")
    (synopsis "Build Helper Plugin for Maven")
    (description "This plugin contains various small independent goals to assist with the Maven build lifecycle.")
    (license license:expat)))

(define java-plexus-java-1
  (package
    (inherit java-plexus-java)
    (version "1.2.0")
    (source (origin
              (inherit (package-source java-plexus-java))
              (uri (git-reference
                     (url "https://github.com/codehaus-plexus/plexus-languages")
                     (commit (string-append "plexus-languages-" version))))
              (file-name (git-file-name "java-plexus-java" version))
              (sha256
                (base32 "0myfp1bwncw3jg7cknn44qy55hwdp1917cgraiajqwmghif18gxs"))))
    (propagated-inputs (list java-asm-9-mavenized plexus-parent-pom-15))
    (inputs '())
    (native-inputs (list java-junit java-slf4j-nop maven-enforcer-plugin maven-sisu-plugin))
    (build-system maven-build-system)
    (arguments `(#:exclude (("org.apache.maven.plugins" . ("maven-failsafe-plugin" "maven-site-plugin")))
                 #:tests? #f ; tests depend on JUnit 5 which is not packaged in Guix
                 #:phases (modify-phases %standard-phases
                            (add-before 'configure 'patch-dependencies
                              (lambda _
                                (substitute* "plexus-java/pom.xml" ; #:exclude doesn't work for these dependencies
                                  (("org.junit.jupiter") "junit")
                                  (("junit-jupiter") "junit")
                                  (("org.assertj") "junit")
                                  (("assertj-core") "junit")
                                  (("org.mockito") "junit")
                                  (("mockito-core") "junit")
                                  (("mockito-junit") "junit"))))
                            (add-before 'build 'fix-poms
                              (lambda _  ; workaround issues in maven-build-system)
                                (substitute* "pom.xml"
                                  (("<version></version>") "")
                                  (("<artifactId>maven-enforcer-plugin</artifactId>" all)
                                    (string-append all "<version>" ,(package-version maven-enforcer-plugin) "</version>")))))
                            (add-before 'build 'remove-tests
                              (lambda _  ; workaround issues in maven-build-system)
                                (delete-file-recursively "plexus-java/src/test"))))))))

(define maven-artifact-transfer-fixed
  (package
    (inherit maven-artifact-transfer)
    (propagated-inputs
      (modify-inputs (package-propagated-inputs maven-artifact-transfer)
        (append maven-parent-pom-34)))
    (arguments
      (substitute-keyword-arguments (package-arguments maven-artifact-transfer)
        ((#:phases phases)
          `(modify-phases ,phases
             (add-before 'install 'fix-parent
               (lambda _
                 (substitute* "pom.xml"
                   (("<relativePath>.+</relativePath>") ""))))))))))
(define maven-core-fixed
  (package
    (inherit maven-core)
    (arguments
      (substitute-keyword-arguments (package-arguments maven-core)
        ((#:phases phases)
          `(modify-phases ,phases
             (add-after 'fix-plugin-versions 'fix-issue-73300
               (lambda _
                 (substitute* '("build/classes/META-INF/plexus/default-bindings.xml"
                                 "build/classes/META-INF/plexus/components.xml")
                   (("maven-surefire-plugin:[^:<]+")
                     (string-append "maven-surefire-plugin:"
                       ,(package-version maven-surefire-plugin))))))))))))
(define fix-maven-system-bugs (package-input-rewriting
                               `((,maven-artifact-transfer . ,maven-artifact-transfer-fixed)
                                 (,maven-core . ,maven-core-fixed))))

(define java-auto-value
  (package
    (name "java-auto-value")
    (version "1.11.0")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/google/auto.git")
               (commit (string-append "auto-value-" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "14p23vwv1bc8qrk5yrgx0x567dj4if81qq6hcfy4bnxm3k85prcj"))
        (patches '("patches/java-auto-value-remove-test-deps.patch"))))
    (build-system maven-build-system)
    (inputs (list java-auto-service-processor java-error-prone-annotations java-jspecify java-plexus-java-1))
    (propagated-inputs
      (list java-asm-9-mavenized java-auto-common java-auto-service-annotations java-escapevelocity java-guava java-gradle-incap java-poet))
    (arguments
      `(#:exclude (("org.apache.maven.plugins" . ("maven-invoker-plugin" "maven-shade-plugin"))
                   ("org.junit". ("junit-bom")))
         #:maven ,(fix-maven-system-bugs maven)
         #:maven-plugins (("maven-compiler-plugin" ,(fix-maven-system-bugs maven-compiler-plugin))
                          ("maven-jar-plugin" ,(fix-maven-system-bugs maven-jar-plugin))
                          ("maven-install-plugin" ,(fix-maven-system-bugs maven-install-plugin))
                          ("maven-resources-plugin" ,(fix-maven-system-bugs maven-resources-plugin))
                          ("maven-surefire-plugin" ,(fix-maven-system-bugs maven-surefire-plugin)))
         #:tests? #f ; TODO
         #:phases (modify-phases %standard-phases
                   (add-after 'unpack 'move-package-directory ; Workaround #:pom-file not working
                     (lambda _
                       ;; Delete everything except this specific module (and ignore current/parent directory links)
                       (use-modules (ice-9 ftw) (ice-9 regex))
                       (for-each (lambda (f)
                                   (delete-file-recursively f))
                         (filter (lambda (n)
                                   (not (regexp-match? (string-match
                                                         "^(\\.+|value)$" n))))
                           (scandir ".")))
                       (copy-recursively "value" ".")
                       (delete-file-recursively "value")))
                   (add-after 'move-package-directory 'remove-tests
                     (lambda _
                       (delete-file-recursively "src/it")
                       (delete-file-recursively "src/test")))
                   (add-after 'move-package-directory 'patch-dependencies
                     (lambda _ ;; Workaround '#:exclude' not working for this dependencies
                       (substitute* (find-files "." "pom\\.xml$")
                         (("<artifactId>incap-processor</artifactId>") "<artifactId>incap</artifactId>")))) ; TODO: remove this replacement
                   )))
    (home-page "https://github.com/google/auto/tree/main/value")
    (synopsis "Generate immutable value classes for Java 8+")
    (description "AutoValue provides an easier way to create immutable value classes, with a lot less code and less room for error, while not restricting your freedom to code almost any aspect of your class exactly the way you want it.")
    (license license:asl2.0)))

(define google-closure-compiler-201603
  (package
    (name "google-closure-compiler")
    (version "20160315")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               (url "https://github.com/google/closure-compiler.git")
               (commit (string-append "v" version))))
        (file-name (git-file-name name version))
        (sha256 (base32 "10qhvkvb3hf0j9c31d2bzblryps72029gfaada54kzqv7b33hx1h"))
        (patches '("patches/google-closure-compiler-truth.patch" "patches/google-closure-compiler-no-shade.patch"))))
    (native-inputs (list ant/java8 java-junit java-truth))
    (propagated-inputs (list java-args4j java-gson java-guava-patched-20 java-jsr305 java-sonatype-oss-parent-pom-9
                             java-protobuf-api-2.5))
    (build-system ant-build-system)
    (arguments
      `(#:test-target "test"
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'patch-subjects
                     (lambda _
                       (use-modules (ice-9 string-fun))
                       (substitute* (find-files "." "(Es6InlineTypesNotYetParsedTest|JsdocToEs6TypedConverterTest|Subject)\\.java$")
                         (("import static com.google.common.truth.Truth.THROW_ASSERTION_ERROR") "")
                         (("FailureStrategy") "FailureMetadata")
                         (("Subject<([^,]+),[[:space:]]*([^>]+)>[[:space:]]*\\{" _ subject type)
                           (string-append "Subject{"
                             subject "(FailureMetadata m,Object a,Class<Void> v){this(m,(" type ")a);} "
                             "private final " type " actual;"))
                         (("super\\([^,]+,[[:space:]]*([^\\)]+)\\);" all argument)
                           (string-append all "this.actual = " argument ";"))
                         (("getSubject\\(\\)") "actual")
                         (("new[[:space:]]+([^\\(]+)\\(THROW_ASSERTION_ERROR,[[:space:]]*([^)]+)\\)" _ subject argument)
                           (string-append
                             "com.google.common.truth.Truth.assertAbout(new Subject.Factory<" subject ",Object>(){"
                             "@Override public " subject " createSubject(FailureMetadata m, Object a){"
                             "return new " subject "(m,a,Void.TYPE);"
                             "}}).that(" argument ")")))))
                   (add-before 'build 'patch-tests
                     (lambda _
                       (substitute* (find-files "test" "\\.java$")
                         (("\\.withFailureMessage\\(") ".withMessage(")
                         (("\\.isSameAs\\(") ".isSameInstanceAs(")
                         (("assertThat\\((.+)\\)\\.named\\((\"[^\"]+\")\\)" _ actual name)
                           (string-append
                             "com.google.common.truth.Truth.assertWithMessage(" name ")"
                             ".that(" actual ")")))))
                   (add-after 'unpack 'remove-jars
                     (lambda _
                       (delete-file-recursively "lib")))
                   (add-before 'build 'link-dependencies
                     (lambda* (#:key inputs #:allow-other-keys)
                       (mkdir-p "lib")
                       (for-each (lambda (f)
                                   (symlink
                                     (string-append (assoc-ref inputs "ant") "/lib/" f)
                                     (string-append "lib/" f)))
                         (list "ant.jar" "ant-launcher.jar"))
                       (symlink
                         (car (find-files (assoc-ref inputs "java-truth") "truth-[[:digit:].]+\\.jar$"))
                         "lib/truth.jar")
                       (for-each (lambda (pair)
                                   (let* ((p (car pair))
                                           (target-name (cdr pair))
                                           (allJars (find-files (assoc-ref
                                                                 inputs p) 
                                                      "\\.jar$"))
                                           (mainJar (if (= 1
                                                          (length allJars))
                                                      (car allJars)
                                                      (throw 'no-or-multiple-jars-found
                                                        p))))

                                     (symlink mainJar
                                       (string-append "lib/" target-name ".jar"))))
                         '(("java-args4j" . "args4j")
                           ("java-guava" . "guava")
                           ("java-gson" . "gson")
                           ("java-jsr305" . "jsr305")
                           ("java-junit" . "junit")
                           ("java-protobuf-api" . "protobuf-java")))))
                   (add-before 'install 'remove-dependencies
                     (lambda _
                       (delete-file-recursively "lib")))
                   (add-before 'install 'patch-pom
                     (lambda _
                       (substitute* '("pom.xml" "pom-main.xml" "pom-main-unshaded.xml")
                         (("1.0-SNAPSHOT") ,version))))
                   (add-before 'install 'install-parent-pom
                     (install-pom-file "pom.xml"))
                   (add-before 'install 'install-main-pom
                     (install-pom-file "pom-main.xml"))
                   (replace 'install
                     (install-from-pom "pom-main-unshaded.xml")))))
; TODO   (native-inputs (list maven-enforcer-plugin maven-build-helper-plugin))
;    (build-system maven-build-system)
;    (arguments
;      `(#:phases (modify-phases %standard-phases
;                   (add-after 'unpack 'patch-pom-structure
;                     (lambda _
;                       (delete-file "pom-gwt.xml")
;                       (delete-file "pom-main-shaded.xml")
;
;                       ; Workaround maven-build-system not understanding pom-*.xml modules
;                       (mkdir-p "main/unshaded")
;                       (substitute* (list "pom.xml" "pom-main.xml" "pom-main-unshaded.xml")
;                         (("/pom.xml</module>") "</module>")
;                         (("<module>pom-") "<module>")
;                         ((".xml</module>") "</module>"))
;                       (rename-file "pom-main.xml" "main/pom.xml")
;                       (rename-file "pom-main-unshaded.xml" "main/unshaded/pom.xml")))
;                   (add-before 'build 'patch-sonatype-oss-parent
;                      (lambda _
;                        (substitute* "build-home/.m2/repository/org/sonatype/oss/oss-parent/9/oss-parent-9.pom"
;                          (("1.2") ,(package-version maven-enforcer-plugin)))))
;                   (add-before 'build 'patch-poms
;                      (lambda _
;                        (substitute* "pom-parent.pom"
;                          (("2.6") ,(package-version maven-resources-plugin)))))
;                   )))
    (home-page "https://developers.google.com/closure/compiler/")
    (synopsis "JavaScript optimizing compiler")
    (description "a tool for making JavaScript download and run faster. Instead of compiling from a source language to machine code, it compiles from JavaScript to better JavaScript. It parses your JavaScript, analyzes it, removes dead code and rewrites and minimizes what's left. It also checks syntax, variable references, and types, and warns about common JavaScript pitfalls.")
    (license license:asl2.0)))

; TODO (define google-closure-compiler
;  (package
;    (name "google-closure-compiler")
;    (version "20240317")
;    (source
;      (origin
;        (method git-fetch)
;        (uri (git-reference
;               (url "https://github.com/google/closure-compiler.git")
;               (commit (string-append "v" version))))
;        (file-name (git-file-name name version))
;        (sha256 (base32 "0pdwggiwymk2in1kk8kxwa92422naqrfarb5zvwmjmqd21587zqf"))))
;    (native-inputs (list java-error-prone-annotations java-jspecify node protobuf))
;    (propagated-inputs
;      (list java-args4j java-auto-value java-gson java-guava java-protobuf-api))
;    (build-system ant-build-system)
;    (arguments
;      `(#:jar-name "closure-compiler-unshaded.jar"
;        #:jdk ,openjdk11
;        #:phases (modify-phases %standard-phases
;          (add-before 'build 'fix-jspecify-package
;            (lambda _
;              (substitute* (find-files "src" ".*\\.java$")
;                (("org.jspecify.nullness") "org.jspecify.annotations"))))
;          (add-before 'build 'remove-sources
;            (lambda _
;              (delete-file-recursively "src/com/google/debugging/sourcemap/super")
;              (delete-file-recursively "src/com/google/javascript/jscomp/j2clbuild")
;              (delete-file-recursively "src/com/google/javascript/jscomp/resources/super")
;              (delete-file-recursively "src/com/google/javascript/rhino/testing/super-j2cl")))
;          (add-before 'build 'generate-sources
;            (lambda* (#:key inputs #:allow-other-keys)
;              (invoke (string-append (assoc-ref inputs "protobuf")
;                        "/bin/protoc")
;                "--java_out=src"
;                "--proto_path=."
;                "src/com/google/debugging/sourcemap/proto/mapping.proto"
;                "src/com/google/javascript/jscomp/conformance/conformance.proto"
;                "src/com/google/javascript/jscomp/instrumentation/reporter/proto/profile.proto"
;                "src/com/google/javascript/rhino/typed_ast/optimization_jsdoc.proto"
;                "src/com/google/javascript/rhino/typed_ast/source_file.proto"
;                "src/com/google/javascript/rhino/typed_ast/types.proto"
;                "src/com/google/javascript/rhino/typed_ast/typed_ast.proto"))))))
;    (home-page "https://developers.google.com/closure/compiler/")
;    (synopsis "JavaScript optimizing compiler")
;    (description "a tool for making JavaScript download and run faster. Instead of compiling from a source language to machine code, it compiles from JavaScript to better JavaScript. It parses your JavaScript, analyzes it, removes dead code and rewrites and minimizes what's left. It also checks syntax, variable references, and types, and warns about common JavaScript pitfalls.")
;    (license license:asl2.0)))

(define kotlin-1.1.2-5
  (let ((inherited-package kotlin-1.1.2-5-bootstrap)
        (version "1.1.2-5")
        (sha256sum "0lrq7bwds0iaczvs7p3xijlycdcfqgh11sb09b88pl04hwfjx48b"))
    (package
      (inherit inherited-package)
      (version version)
      (source
        (origin
          (inherit (package-source inherited-package))
          (patches '("patches/kotlin-1.1.2-5-full.patch" "patches/kotlin-0.10.1426-pack-jar.patch"
             "patches/kotlin-1.1.2-eap-44-pack-jar-2.patch" ; TODO: remove this patch
             "patches/kotlin-1.1.0-dev-3204-sdk172.patch"
             "patches/kotlin-1.1.2-dev-141-remove-proguard.patch"))))
      (arguments
        `(,@(substitute-keyword-arguments (package-arguments inherited-package)
              ((#:make-flags make-flags)
                #~(list
                    (string-append "-Dkotlin-home=" #$output)
                    "-Dshrink=false"
                    (string-append "-Dbuild.number="
                      #$version)
                    (string-append "-Dbootstrap.compiler.home="
                      #$inherited-package)))
              ((#:phases inherited-phases)
                   `(modify-phases ,inherited-phases
                      (add-before 'build 'set-release-mode
                        (lambda _
                          (substitute* "build.xml"
                            (("\\$\\{bootstrap\\.or\\.local\\.build\\}") "false"))))
                      (add-before 'build 'prepare-idea-lib-javac2
                        (lambda* (#:key inputs #:allow-other-keys)
                          (mkdir-p "ideaSDK/lib")
                          (symlink (string-append
                                     (assoc-ref inputs "intellij-compiler-javac2")
                                     "/share/java/intellij-compiler-javac2.jar")
                            "ideaSDK/lib/javac2.jar")))
                      (add-after 'prepare-dependencies 'prepare-closure-compiler
                        (lambda _
                          ;; build.xml expects exact file names in dependencies directory
                          (mkdir-p "dependencies")
                          (symlink  (string-append
                                          ,google-closure-compiler-201603
                                          "/lib/m2/com/google/javascript/closure-compiler-unshaded/"
                                          ,(package-version google-closure-compiler-201603)
                                          "/closure-compiler-unshaded-"
                                          ,(package-version google-closure-compiler-201603)
                                          ".jar")
                            "dependencies/closure-compiler.jar")))
                      (add-after 'prepare-dependencies 'prepare-ideasdk-lib-junit
                        (lambda _
                          ;; build.xml expects exact file names in dependencies directory
                          (mkdir-p "ideaSDK/lib")
                          (symlink  (string-append
                                          ,java-junit
                                          "/lib/m2/junit/junit/"
                                          ,(package-version java-junit)
                                          "/junit-"
                                          ,(package-version java-junit)
                                          ".jar")
                            "ideaSDK/lib/junit-4.12.jar")))
                      (add-after 'prepare-dependencies 'prepare-protobuf ; TODO: replace patched protobuf with this
                        (lambda _
                          ;; build.xml expects exact file names in dependencies directory
                          (mkdir-p "dependencies")
                          (symlink  (string-append
                                          ,java-protobuf-api-2.5
                                          "/share/java/protobuf.jar")
                            "dependencies/protobuf.jar")))
                      (delete 'remove-js-compiler-cli)
                      (delete 'remove-targets)))))))))

(define java-json-org-20160807
  (package
    (name "java-json-org")
    (version "20160807")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/stleary/JSON-java/archive/"
                           version ".tar.gz"))
       (sha256
        (base32 "1h362adxjgvk3sp7qn18r2w1il5a20ppd8zm9vn1x636p8mfbk83"))))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "json-org.jar"
       #:source-dir "."
       #:tests? #f))
    (home-page "https://github.com/stleary/JSON-java")
    (synopsis "Reference implementation of a JSON package in Java")
    (description "JSON-java is a reference implementation of a JSON package in Java.")
    (license license:public-domain)))

(define java-streamex-0.6.2
  (package
    (name "java-streamex")
    (version "0.6.2")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/amaembo/streamex/archive/"
                           "refs/tags/streamex-" version ".tar.gz"))
       (sha256
        (base32 "0014x41vk5zvrs06kqwm5cwbkbc55g7nlz8k7m1gb1i6bj1yjd4c"))))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "streamex-0.6.2.jar"
       #:source-dir "src/main/java"
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")
       #:tests? #f))
    (home-page "https://github.com/amaembo/streamex")
    (synopsis "Enhancing Java streams")
    (description "StreamEx provides enhancements for Java streams.")
    (license license:asl2.0)))

(define java-javaslang-match-2.0.6
  (package
    (name "java-javaslang-match")
    (version "2.0.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://repo1.maven.org/maven2/io/"
                           "javaslang/javaslang-match/" version
                           "/javaslang-match-" version "-sources.jar"))
       (sha256
        (base32 "10c8njvs1l9ml1xvkxll8y9y2ld0b3gvqbdv7pn9yphr5i1qz806"))))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "javaslang-match-2.0.6.jar"
       #:source-dir "."
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (add-after 'configure 'disable-annotation-processing
           (lambda _
             (substitute* "build.xml"
               (("<javac includeantruntime=\"false\" srcdir=\"\\.\" destdir=\"\\$\\{classes.dir\\}\">" all)
                (string-append all "<compilerarg value=\"-proc:none\"/>"))))))))
    (home-page "http://www.javaslang.io")
    (synopsis "Pattern matching support for Javaslang")
    (description "Javaslang Match provides annotations and an annotation processor
for Javaslang pattern matching.")
    (license license:asl2.0)))

(define java-javaslang-2.0.6
  (package
    (name "java-javaslang")
    (version "2.0.6")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://repo1.maven.org/maven2/io/"
                           "javaslang/javaslang/" version
                           "/javaslang-" version "-sources.jar"))
       (sha256
        (base32 "0hr8p06vz4xbzw5lvilm507mmvrqhzi7lhgpchj2xc0h1lmhwgqn"))))
    (build-system ant-build-system)
    (arguments
     `(#:jar-name "javaslang-2.0.6.jar"
       #:source-dir "."
       #:make-flags (list "-Dant.build.javac.source=1.8"
                          "-Dant.build.javac.target=1.8")
       #:tests? #f))
    (native-inputs
     (list java-javaslang-match-2.0.6))
    (home-page "http://www.javaslang.io")
    (synopsis "Functional library for Java 8")
    (description "Javaslang is a functional library for Java 8.")
    (license license:asl2.0)))

(define java-sonatype-aether-connector-wagon-1.13
  (package
    (inherit java-sonatype-aether-api-1.13)
    (name "java-sonatype-aether-connector-wagon")
    (arguments
     `(#:jar-name "aether-connector-wagon.jar"
       #:source-dir "aether-connector-wagon/src/main/java"
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (add-before 'build 'fix-pom
           (lambda _
             (substitute* "aether-connector-wagon/pom.xml"
               (("org.sonatype.sisu") "org.codehaus.plexus")
               (("sisu-inject-plexus") "plexus-container-default"))))
         (add-after 'build 'generate-metadata
           (lambda _
             (invoke "java" "-cp" (string-append (getenv "CLASSPATH")
                                                 ":build/classes")
                     "org.codehaus.plexus.metadata.PlexusMetadataGeneratorCli"
                     "--source" "aether-connector-wagon/src/main/java"
                     "--output" "build/classes/META-INF/plexus/components.xml"
                     "--classes" "build/classes"
                     "--descriptors" "build/classes/META-INF")))
         (add-after 'generate-metadata 'rebuild
           (lambda _
             (invoke "ant" "jar")))
         (replace 'install
           (install-from-pom "aether-connector-wagon/pom.xml")))))
    (propagated-inputs
     (list java-sonatype-aether-api-1.13
           java-sonatype-aether-spi-1.13
           java-sonatype-aether-util-1.13
           java-plexus-classworlds
           java-plexus-component-annotations
           java-plexus-container-default
           java-plexus-utils
           maven-wagon-provider-api))
    (native-inputs
     (list java-plexus-component-metadata))
    (synopsis "Sonatype Aether Wagon connector")
    (description
     "This package contains the Sonatype Aether 1.13 Wagon connector used by
Gradle's legacy Maven deployer.")))

(define java-proguard-gradle-5-2-1
  (package
    (name "java-proguard-gradle")
    (version "5.2.1")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/Guardsquare/proguard/archive/"
                           "refs/tags/proguard" version ".tar.gz"))
       (sha256
        (base32 "06mj7a2wwjvnag2281navwg4rbhrvjwwg3n3ky5sadyd4axnbi8l"))
       (patches '("patches/proguard-5.2.1-jdk8-optional.patch"))
       (modules '((guix build utils)))
       (snippet `(for-each delete-file
                            (find-files "." ".*\\.(class|jar|zip)$")))))
    (build-system ant-build-system)
    (native-inputs
     (list gradle-package))
    (arguments
     `(#:jdk ,openjdk9
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-13))
             (let ((gradle-classpath
                    (string-join
                     (find-files (assoc-ref inputs "gradle") "\\.jar$")
                     ":")))
               (invoke "ant" "-f" "buildscripts/build.xml" "proguard")
               (invoke "javac" "-source" "1.8" "-target" "1.8"
                       "-cp" (string-append gradle-classpath ":classes")
                       "-d" "classes"
                       "src/proguard/gradle/ProGuardTask.java")
               (invoke "jar" "cf" "lib/proguard-gradle.jar"
                       "-C" "classes" "proguard/gradle"))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2")))
               (define (group-path group)
                 (string-map (lambda (c)
                               (if (char=? c #\.) #\/ c))
                             group))
               (define (artifact-base group artifact version)
                 (string-append m2 "/" (group-path group) "/" artifact "/"
                                version "/" artifact "-" version))
               (define (write-pom group artifact version dependencies)
                 (call-with-output-file
                     (string-append (artifact-base group artifact version)
                                    ".pom")
                   (lambda (port)
                     (format port
                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
                             group artifact version)
                     (unless (null? dependencies)
                       (display "  <dependencies>\n" port)
                       (for-each
                        (lambda (dependency)
                          (format port
                                  "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                  (list-ref dependency 0)
                                  (list-ref dependency 1)
                                  (list-ref dependency 2)))
                        dependencies)
                       (display "  </dependencies>\n" port))
                     (display "</project>\n" port))))
               (define (install-artifact group artifact version jar dependencies)
                 (let ((base (artifact-base group artifact version)))
                   (mkdir-p (dirname base))
                   (copy-file jar (string-append base ".jar"))
                   (write-pom group artifact version dependencies)))
               (install-artifact "net.sf.proguard" "proguard-base" ,version
                                 "lib/proguard.jar" '())
               (install-artifact
                "net.sf.proguard" "proguard-gradle" ,version
                "lib/proguard-gradle.jar"
                (list (list "net.sf.proguard" "proguard-base" ,version)))))))))
    (home-page "https://www.guardsquare.com/proguard")
    (synopsis "ProGuard Gradle task")
    (description
     "This package builds ProGuard and its Gradle task from source and installs
them into a local Maven repository layout.")
    (license license:gpl2+)))

(define* (gradle-shadow-plugin-package version hash patches
                                       #:key (use-gradle-groovy? #f))
  (package
    (name "gradle-shadow-plugin")
    (version version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/johnrengelman/shadow/archive/"
                           "refs/tags/" version ".tar.gz"))
       (sha256
        (base32 hash))
       (patches patches)
       (modules '((guix build utils)))
       (snippet `(for-each delete-file
                            (find-files "." ".*\\.(class|jar|zip)$")))))
    (build-system ant-build-system)
    (native-inputs
     (append (list gradle-package)
             (if use-gradle-groovy? '() (list groovy))
             (list ant
                   java-asm-8
                   java-asm-commons-8
                   java-commons-io
                   java-jdom2
                   java-javax-inject-java6
                   java-plexus-utils)))
    (arguments
     `(#:jdk ,openjdk9
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-1)
                          (srfi srfi-13))
             (let* ((classes "build/classes")
                    (classpath
                     (string-join
                      (append-map
                       (lambda (input)
                         (find-files (assoc-ref inputs input) "\\.jar$"))
                       '("gradle" ,@(if use-gradle-groovy? '() '("groovy"))
                         "java-asm" "java-asm-commons"
                         "java-commons-io" "java-jdom" "java-javax-inject"
                         "java-plexus-utils"))
                      ":")))
               (mkdir-p classes)
               ,(if use-gradle-groovy?
                    '(apply invoke "java" "-cp" classpath
                            "org.codehaus.groovy.tools.FileSystemCompiler"
                            "-classpath" classpath "-j" "-d" classes
                            (find-files "src/main/groovy" "\\.(groovy|java)$"))
                    '(apply invoke "groovyc" "-classpath" classpath "-d" classes
                            (find-files "src/main/groovy" "\\.(groovy|java)$")))
               (copy-recursively "src/main/resources" classes)
               (invoke "jar" "cf" "build/shadow.jar" "-C" classes "."))))
         (replace 'install
           (lambda* (#:key inputs outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2")))
               (define (group-path group)
                 (string-map (lambda (c)
                               (if (char=? c #\.) #\/ c))
                             group))
               (define (artifact-base group artifact version)
                 (string-append m2 "/" (group-path group) "/" artifact "/"
                                version "/" artifact "-" version))
               (define (write-pom group artifact version dependencies)
                 (call-with-output-file
                     (string-append (artifact-base group artifact version)
                                    ".pom")
                   (lambda (port)
                     (format port
                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
                             group artifact version)
                     (unless (null? dependencies)
                       (display "  <dependencies>\n" port)
                       (for-each
                        (lambda (dependency)
                          (format port
                                  "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                  (list-ref dependency 0)
                                  (list-ref dependency 1)
                                  (list-ref dependency 2)))
                        dependencies)
                       (display "  </dependencies>\n" port))
                     (display "</project>\n" port))))
               (define (install-artifact group artifact version jar dependencies)
                 (let ((base (artifact-base group artifact version)))
                   (mkdir-p (dirname base))
                   (copy-file jar (string-append base ".jar"))
                   (write-pom group artifact version dependencies)))
               (install-artifact
                "org.apache.ant" "ant" ,(package-version ant)
                (string-append (assoc-ref inputs "ant") "/lib/ant.jar")
                '())
               (install-artifact
                "com.github.jengelman.gradle.plugins" "shadow" ,version
                "build/shadow.jar"
                (list
                 (list "org.apache.ant" "ant" ,(package-version ant))
                 (list "org.jdom" "jdom2" ,(package-version java-jdom2))
                 (list "org.ow2.asm" "asm" ,(package-version java-asm-8))
                 (list "org.ow2.asm" "asm-commons"
                       ,(package-version java-asm-8))
                 (list "commons-io" "commons-io"
                       ,(package-version java-commons-io))
                 (list "org.codehaus.plexus" "plexus-utils"
                       ,(package-version java-plexus-utils))
                 (list "javax.inject" "javax.inject"
                       ,(package-version java-javax-inject-java6)))))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://github.com/johnrengelman/shadow")
    (synopsis "Gradle plugin for creating shaded jars")
    (description
     "This package builds the Shadow Gradle plugin from source and installs it
and its Guix-provided runtime dependencies into a local Maven repository layout.")
    (license license:asl2.0)))

(define gradle-shadow-plugin-1-2-4
  (gradle-shadow-plugin-package
   "1.2.4" "0fzbwsrd18ylb3x234b4km6ghdv62vaqn0kqzd9qqgrhrlnd3vha"
   '("patches/gradle-shadow-plugin-1.2.4-gradle-4.5.patch")))

(define gradle-shadow-plugin-2-0-1
  (gradle-shadow-plugin-package
   "2.0.1" "0z40j2vz067i60pzkjlrmd8h0if98fkmm1ingpdxksn76mf3i5d0"
   '() #:use-gradle-groovy? #t))

(define (gradle-node-plugin-package version sha256sum)
  (package
    (name (string-append "gradle-node-plugin-" version))
    (version version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/srs/gradle-node-plugin/archive/"
                           "refs/tags/v" version ".tar.gz"))
       (sha256
        (base32 sha256sum))
       (modules '((guix build utils)))
       (snippet `(for-each delete-file
                            (find-files "." ".*\\.(class|jar|zip)$")))))
    (build-system ant-build-system)
    (native-inputs
     (list gradle-package
           groovy))
    (arguments
     `(#:jdk ,openjdk9
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-13))
             (let* ((classes "build/classes")
                    (classpath
                     (string-join
                      (append (find-files (assoc-ref inputs "gradle") "\\.jar$")
                              (find-files (assoc-ref inputs "groovy") "\\.jar$"))
                      ":")))
               (mkdir-p classes)
               (apply invoke "groovyc" "-classpath" classpath "-d" classes
                      (find-files "src/main/groovy" "\\.(groovy|java)$"))
               (copy-recursively "src/main/resources" classes)
               (invoke "jar" "cf" "build/gradle-node-plugin.jar"
                       "-C" classes "."))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2")))
               (define (group-path group)
                 (string-map (lambda (c)
                               (if (char=? c #\.) #\/ c))
                             group))
               (define (artifact-base group artifact version)
                 (string-append m2 "/" (group-path group) "/" artifact "/"
                                version "/" artifact "-" version))
               (define (write-pom group artifact version dependencies)
                 (call-with-output-file
                     (string-append (artifact-base group artifact version)
                                    ".pom")
                   (lambda (port)
                     (format port
                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
                             group artifact version)
                     (unless (null? dependencies)
                       (display "  <dependencies>\n" port)
                       (for-each
                        (lambda (dependency)
                          (format port
                                  "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                  (list-ref dependency 0)
                                  (list-ref dependency 1)
                                  (list-ref dependency 2)))
                        dependencies)
                       (display "  </dependencies>\n" port))
                     (display "</project>\n" port))))
               (define (install-artifact group artifact version jar dependencies)
                 (let ((base (artifact-base group artifact version)))
                   (mkdir-p (dirname base))
                   (copy-file jar (string-append base ".jar"))
                   (write-pom group artifact version dependencies)))
               (install-artifact "com.moowork.gradle" "gradle-node-plugin"
                                 ,version "build/gradle-node-plugin.jar"
                                 '()))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://github.com/srs/gradle-node-plugin")
    (synopsis "Gradle plugin for Node.js")
    (description
     "This package builds the Moowork Gradle Node plugin from source and
installs it into a local Maven repository layout.")
    (license license:asl2.0)))

(define gradle-node-plugin-0-11
  (gradle-node-plugin-package
   "0.11"
   "1d4r9dljdz06m1bvrfr1a1l8y59kqrgqw1vj3rw4drfjc9q3yign"))

(define gradle-node-plugin-1-2-0
  (gradle-node-plugin-package
   "1.2.0"
   "0mr8lnzisnifsi3zkrhv3pfc9lj35420cz2rrbm6hlj0j1m2drbw"))

(define gradle-karma-plugin-1-4-4
  (package
    (name "gradle-karma-plugin")
    (version "1.4.4")
    (source
     (origin
       (method url-fetch)
       (uri "https://github.com/craigburke/karma-gradle/archive/0070cbf5e1f6408a7dd8af046bdbf2ed6fcfe943.tar.gz")
       (file-name (string-append "karma-gradle-" version ".tar.gz"))
       (sha256
        (base32 "1ib13lsdqv9jxsiqix2zr6k65bxrb46bmpbr39b98qy410cyzy5l"))
       (modules '((guix build utils)))
       (snippet `(for-each delete-file
                            (find-files "." ".*\\.(class|jar|zip)$")))))
    (build-system ant-build-system)
    (native-inputs
     (list gradle-package
           groovy
           gradle-node-plugin-0-11))
    (arguments
     `(#:jdk ,openjdk9
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-13))
             (let* ((classes "build/classes")
                    (classpath
                     (string-join
                      (append (find-files (assoc-ref inputs "gradle") "\\.jar$")
                              (find-files (assoc-ref inputs "groovy") "\\.jar$")
                              (find-files (assoc-ref inputs "gradle-node-plugin-0.11")
                                          "\\.jar$"))
                      ":")))
               (mkdir-p classes)
               (apply invoke "groovyc" "-classpath" classpath "-d" classes
                      (find-files "src/main/groovy" "\\.(groovy|java)$"))
               (copy-recursively "src/main/resources" classes)
               (invoke "jar" "cf" "build/karma.jar" "-C" classes "."))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2")))
               (define (group-path group)
                 (string-map (lambda (c)
                               (if (char=? c #\.) #\/ c))
                             group))
               (define (artifact-base group artifact version)
                 (string-append m2 "/" (group-path group) "/" artifact "/"
                                version "/" artifact "-" version))
               (define (write-pom group artifact version dependencies)
                 (call-with-output-file
                     (string-append (artifact-base group artifact version)
                                    ".pom")
                   (lambda (port)
                     (format port
                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
                             group artifact version)
                     (unless (null? dependencies)
                       (display "  <dependencies>\n" port)
                       (for-each
                        (lambda (dependency)
                          (format port
                                  "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                  (list-ref dependency 0)
                                  (list-ref dependency 1)
                                  (list-ref dependency 2)))
                        dependencies)
                       (display "  </dependencies>\n" port))
                     (display "</project>\n" port))))
               (define (install-artifact group artifact version jar dependencies)
                 (let ((base (artifact-base group artifact version)))
                   (mkdir-p (dirname base))
                   (copy-file jar (string-append base ".jar"))
                   (write-pom group artifact version dependencies)))
               (install-artifact
                "com.craigburke.gradle" "karma" ,version "build/karma.jar"
                (list (list "com.moowork.gradle" "gradle-node-plugin"
                            ,(package-version gradle-node-plugin-0-11)))))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://github.com/craigburke/karma-gradle")
    (synopsis "Gradle plugin for running tests with Karma")
    (description
     "This package builds the Karma Gradle plugin from official source and
installs it into a local Maven repository layout.")
    (license license:asl2.0)))

(define* (kotlin-gradle-plugin-bootstrap-package version sha256sum bootstrap-compiler
                                                 #:key (sam-with-receiver? #f))
  (package
    (name "kotlin-gradle-plugin-bootstrap")
    (version version)
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://github.com/JetBrains/kotlin/archive/"
                           "refs/tags/v" version ".tar.gz"))
       (file-name (string-append "kotlin-" version ".tar.gz"))
       (sha256
        (base32 sha256sum))
       (patches (list (string-append
                       "patches/kotlin-gradle-plugin-bootstrap-"
                       version ".patch")))
       (modules '((guix build utils)))
       (snippet `(for-each delete-file
                            (find-files "." ".*\\.(a|class|exe|jar|so|zip)$")))))
    (native-inputs
     (list bootstrap-compiler
           gradle-package
           gradle-karma-plugin-1-4-4
           gradle-node-plugin-0-11
           gradle-node-plugin-1-2-0
           groovy
           gradle-shadow-plugin-1-2-4
           intellij-annotations-172
           java-asm-8
           java-asm-commons-8
           java-commons-io
           java-commons-lang
           java-hamcrest-core
           java-hamcrest-parent-pom
           java-jdom2
           java-javax-inject-java6
           java-junit
           java-plexus-utils
           java-protobuf-api-2.6.1
           java-proguard-gradle-5-2-1
           java-slf4j-api))
    (build-system ant-build-system)
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-1)
                          (srfi srfi-13))
             (let* ((classes "build/classes")
                    (api-classes "build/api-classes")
                    (java-classes "build/java-classes")
                    (jars "build/jars")
                    (kotlin-lib
                     (string-append
                      (or (assoc-ref inputs "kotlin-compiler")
                          (assoc-ref inputs "kotlin-source")
                          (assoc-ref inputs "kotlin"))
                      "/lib"))
                    (gradle-lib (string-append (assoc-ref inputs "gradle") "/lib"))
                    (kotlin-classpath
                     (string-join
                      ,(if sam-with-receiver?
                           '(map (lambda (jar) (string-append kotlin-lib "/" jar))
                                 '("kotlin-compiler.jar" "kotlin-stdlib.jar"
                                   "kotlin-reflect.jar" "kotlin-script-runtime.jar"))
                           '(find-files kotlin-lib "\\.jar$"))
                      ":"))
                    (classpath
                     (string-join
                      (append (find-files gradle-lib "\\.jar$")
                              ,(if sam-with-receiver?
                                   '(map (lambda (jar) (string-append kotlin-lib "/" jar))
                                         '("kotlin-stdlib.jar"
                                           "kotlin-compiler-embeddable.jar"
                                           "kotlin-compiler-client-embeddable.jar"
                                           "kotlin-daemon-client.jar"
                                           "annotations-13.0.jar"))
                                   '(find-files kotlin-lib "\\.jar$"))
                              (find-files (assoc-ref inputs "java-commons-io")
                                          "\\.jar$")
                              (find-files (assoc-ref inputs "java-commons-lang")
                                          "\\.jar$")
                              (find-files (assoc-ref inputs "java-javax-inject")
                                          "\\.jar$")
                              (find-files (assoc-ref inputs "java-slf4j-api")
                                          "\\.jar$")
                              ,@(if sam-with-receiver? '()
                                    '((find-files (assoc-ref inputs "groovy")
                                                  "\\.jar$"))))
                      ":"))
                    (api-sources
                     (find-files "libraries/tools/kotlin-gradle-plugin-api/src/main/kotlin"
                                 "\\.kt$"))
                    (plugin-sources
                     (append
                      (find-files "libraries/tools/kotlin-gradle-plugin/src/main/kotlin"
                                  ,(if sam-with-receiver?
                                       '(lambda (file stat)
                                          (and (string-suffix? ".kt" file)
                                               (not (member
                                                     (basename file)
                                                     '("AndroidSubplugin.kt"
                                                       "LegacyAndroidAndroidProjectHandler.kt")))))
                                       "\\.kt$"))
                      (find-files "compiler/compiler-runner/src" "\\.kt$")
                      (find-files
                       "libraries/tools/kotlin-annotation-processing/src/main/kotlin/org/jetbrains/kotlin/annotation"
                       "\\.kt$"))))
               (mkdir-p classes)
               (mkdir-p api-classes)
               (mkdir-p java-classes)
               (mkdir-p jars)
               ,@(if sam-with-receiver?
                     '((substitute* plugin-sources
                         (("org\\.jetbrains\\.kotlin\\.com\\.intellij")
                          "com.intellij")))
                     '())
               (apply invoke "java" "-cp" kotlin-classpath
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect"
                      "-cp" classpath
                      "-d" api-classes
                      api-sources)
               (invoke "jar" "cf" "build/jars/kotlin-gradle-plugin-api.jar"
                       "-C" api-classes ".")
               (invoke "javac" "-source" "1.8" "-target" "1.8"
                       "-cp" (string-append
                              classpath
                              ":build/jars/kotlin-gradle-plugin-api.jar")
                       "-d" java-classes
                       "libraries/tools/kotlin-gradle-plugin/src/main/kotlin/org/jetbrains/kotlin/gradle/plugin/ParentLastURLClassLoader.java")
               (apply invoke "java" "-cp" kotlin-classpath
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect"
                      "-cp" (string-append
                             classpath
                             ":build/jars/kotlin-gradle-plugin-api.jar:"
                             java-classes)
                      "-d" classes
                      plugin-sources)
               (copy-recursively java-classes classes)
               (let ((resources
                      "libraries/tools/kotlin-gradle-plugin/src/main/resources"))
                 (copy-recursively (string-append resources "/META-INF")
                                   (string-append classes "/META-INF"))
                 (copy-file (string-append resources "/project.properties")
                            (string-append classes "/project.properties")))
               ,@(if sam-with-receiver?
                     '((for-each
                        (lambda (file)
                          (delete-file
                           (string-append classes "/META-INF/gradle-plugins/" file)))
                        '("kotlin-android.properties"
                          "kotlin-android-extensions.properties"
                          "org.jetbrains.kotlin.android.properties"
                          "org.jetbrains.kotlin.android.extensions.properties")))
                     '())
               (call-with-output-file (string-append classes "/project.properties")
                 (lambda (port)
                   (format port "project.version=~a~%" ,version)))
               (invoke "jar" "cf" "build/jars/kotlin-gradle-plugin.jar"
                       "-C" classes ".")
               ,@(if sam-with-receiver?
                     '((let* ((directory "build/sam-with-receiver")
                              (source "libraries/tools/kotlin-sam-with-receiver/src/main"))
                         (mkdir-p directory)
                         (with-directory-excursion directory
                           (invoke "jar" "xf"
                                   (string-append
                                    kotlin-lib "/sam-with-receiver-compiler-plugin.jar")))
                         (apply invoke "java" "-cp" kotlin-classpath
                                "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                                "-no-stdlib" "-no-reflect"
                                "-cp" (string-append
                                       classpath ":build/jars/kotlin-gradle-plugin-api.jar")
                                "-d" directory
                                (find-files (string-append source "/kotlin") "\\.kt$"))
                         (copy-recursively (string-append source "/resources/META-INF")
                                           (string-append directory "/META-INF"))
                         (invoke "jar" "cf" "build/jars/kotlin-sam-with-receiver.jar"
                                 "-C" directory ".")))
                     '()))))
         (replace 'install
           (lambda* (#:key inputs outputs #:allow-other-keys)
             (let* ((out (assoc-ref outputs "out"))
                    (m2 (string-append out "/lib/m2"))
                    (jars "build/jars")
                    (daemon-client-jar
                     (string-append jars "/kotlin-daemon-client.jar"))
                    (kotlin-lib
                     (string-append
                      (or (assoc-ref inputs "kotlin-compiler")
                          (assoc-ref inputs "kotlin-source")
                          (assoc-ref inputs "kotlin"))
                      "/lib")))
               (define (group-path group)
                 (string-map (lambda (c)
                               (if (char=? c #\.) #\/ c))
                             group))
               (define (artifact-base group artifact version)
                 (string-append m2 "/" (group-path group) "/" artifact "/"
                                version "/" artifact "-" version))
               (define (write-pom group artifact version dependencies)
                 (call-with-output-file
                     (string-append (artifact-base group artifact version)
                                    ".pom")
                   (lambda (port)
                     (format port
                             "<?xml version=\"1.0\" encoding=\"UTF-8\"?>~%~
<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%~
  <modelVersion>4.0.0</modelVersion>~%~
  <groupId>~a</groupId>~%~
  <artifactId>~a</artifactId>~%~
  <version>~a</version>~%"
                             group artifact version)
                     ,@(if sam-with-receiver?
                           '((unless (string=? group "org.jetbrains.kotlin")
                               (when (string-suffix? ".gradle.plugin" artifact)
                                 (display "  <packaging>pom</packaging>\n" port))))
                           '())
                     (unless (null? dependencies)
                       (display "  <dependencies>\n" port)
                       (for-each
                        (lambda (dependency)
                          (format port
                                  "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                  (list-ref dependency 0)
                                  (list-ref dependency 1)
                                  (list-ref dependency 2)))
                        dependencies)
                       (display "  </dependencies>\n" port))
                     (display "</project>\n" port))))
               (define (install-artifact group artifact version jar dependencies)
                 (let ((base (artifact-base group artifact version)))
                   (mkdir-p (dirname base))
                   (copy-file jar (string-append base ".jar"))
                   (write-pom group artifact version dependencies)))
               (define (jar-without-index jar file-name)
                 (let* ((base (string-append "build/jars-without-index/"
                                             file-name))
                        (classes (string-append base "-classes"))
                        (manifest (string-append classes
                                                 "/META-INF/MANIFEST.MF"))
                        (saved-manifest (string-append base ".manifest"))
                        (clean-jar (string-append base ".jar")))
                   (when (file-exists? classes)
                     (delete-file-recursively classes))
                   (mkdir-p classes)
                   (with-directory-excursion classes
                     (invoke "jar" "xf" jar))
                   (when (file-exists? (string-append classes
                                                      "/META-INF/INDEX.LIST"))
                     (delete-file (string-append classes
                                                 "/META-INF/INDEX.LIST")))
                   (if (file-exists? manifest)
                       (begin
                         (copy-file manifest saved-manifest)
                         (delete-file manifest)
                         (invoke "jar" "cfm" clean-jar saved-manifest
                                 "-C" classes "."))
                       (invoke "jar" "cf" clean-jar "-C" classes "."))
                   clean-jar))
               (define (single-file directory pattern)
                 (let ((files (find-files directory pattern)))
                   (if (= 1 (length files))
                       (car files)
                       (throw 'no-or-multiple-files-found directory pattern files))))
               (define (make-daemon-client-jar)
                 (let ((classes "build/daemon-client-pruned"))
                   (mkdir-p classes)
                   (with-directory-excursion classes
                     (invoke "jar" "xf"
                             (string-append kotlin-lib
                                            "/kotlin-daemon-client.jar"))
                     (delete-file-recursively "net/rubygrapefruit")
                     (when (file-exists? "META-INF/INDEX.LIST")
                       (delete-file "META-INF/INDEX.LIST")))
                   (invoke "jar" "cf" daemon-client-jar
                           "-C" classes ".")))
               (make-daemon-client-jar)
               (copy-recursively (string-append
                                   (assoc-ref inputs "gradle-node-plugin-0.11")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "gradle-node-plugin-1.2.0")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "gradle-karma-plugin")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "gradle-shadow-plugin")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "java-proguard-gradle")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "java-junit")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "java-hamcrest-core")
                                   "/lib/m2")
                                  m2)
               (copy-recursively (string-append
                                   (assoc-ref inputs "java-hamcrest-parent-pom")
                                   "/lib/m2")
                                  m2)
               (define compiler-jar
                 ,(if sam-with-receiver?
                      '(string-append kotlin-lib "/kotlin-compiler-embeddable.jar")
                      '(let ((for-maven (string-append kotlin-lib
                                                        "/kotlin-compiler-for-maven.jar")))
                         (if (file-exists? for-maven)
                             for-maven
                             (string-append kotlin-lib "/kotlin-compiler.jar")))))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-gradle-plugin" ,version
                "build/jars/kotlin-gradle-plugin.jar"
                (list
                 (list "org.jetbrains.kotlin" "kotlin-gradle-plugin-api" ,version)
                 (list "org.jetbrains.kotlin" "kotlin-stdlib" ,version)
                 (list "org.jetbrains.kotlin" "kotlin-compiler-embeddable" ,version)
                 (list "org.jetbrains.kotlin" "kotlin-compiler-client-embeddable"
                       ,version)
                 (list "net.rubygrapefruit" "native-platform" "0.14")
                 (list "org.jetbrains.kotlin" "kotlin-daemon-client" ,version)
                 (list "commons-io" "commons-io"
                       ,(package-version java-commons-io))
                 (list "commons-lang" "commons-lang"
                       ,(package-version java-commons-lang))))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-gradle-plugin-api" ,version
                "build/jars/kotlin-gradle-plugin-api.jar" '())
               ,@(if sam-with-receiver?
                     `((install-artifact
                        "org.jetbrains.kotlin" "kotlin-sam-with-receiver" ,version
                        "build/jars/kotlin-sam-with-receiver.jar"
                        (list
                         (list "org.jetbrains.kotlin" "kotlin-gradle-plugin-api" ,version)
                         (list "org.jetbrains.kotlin" "kotlin-stdlib" ,version)))
                       (install-artifact
                        "org.jetbrains.kotlin" "kotlin-annotation-processing" ,version
                        (jar-without-index
                         (string-append kotlin-lib "/kotlin-annotation-processing.jar")
                         "kotlin-annotation-processing")
                        (list
                         (list "org.jetbrains.kotlin" "kotlin-compiler-embeddable" ,version)))
                       (for-each
                        (lambda (plugin)
                          (let ((marker (string-append plugin ".gradle.plugin")))
                            (mkdir-p (dirname (artifact-base plugin marker ,version)))
                            (write-pom plugin marker ,version
                                       (list (list "org.jetbrains.kotlin"
                                                   "kotlin-gradle-plugin" ,version)))))
                        '("org.jetbrains.kotlin.jvm" "org.jetbrains.kotlin.kapt")))
                     '())
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-stdlib" ,version
                (jar-without-index (string-append kotlin-lib
                                                  "/kotlin-stdlib.jar")
                                   "kotlin-stdlib")
                '())
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-script-runtime" ,version
                (jar-without-index (string-append
                                    kotlin-lib "/kotlin-script-runtime.jar")
                                   "kotlin-script-runtime")
                (list (list "org.jetbrains.kotlin" "kotlin-stdlib" ,version)))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-reflect" ,version
                (jar-without-index (string-append kotlin-lib
                                                  "/kotlin-reflect.jar")
                                   "kotlin-reflect")
                (list (list "org.jetbrains.kotlin" "kotlin-stdlib" ,version)))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-compiler-embeddable" ,version
                (jar-without-index compiler-jar "kotlin-compiler-embeddable")
                (list (list "org.jetbrains.kotlin" "kotlin-stdlib" ,version)
                      (list "org.jetbrains.kotlin" "kotlin-script-runtime"
                            ,version)))
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-compiler-client-embeddable"
                ,version
                (jar-without-index
                 (string-append kotlin-lib
                                "/kotlin-compiler-client-embeddable.jar")
                 "kotlin-compiler-client-embeddable")
               '())
               (install-artifact
                "org.jetbrains.kotlin" "kotlin-daemon-client" ,version
                daemon-client-jar
                (list (list "net.rubygrapefruit" "native-platform" "0.14")))
               (install-artifact
                "net.rubygrapefruit" "native-platform" "0.14"
                (single-file (assoc-ref inputs "gradle")
                             "native-platform-0\\.14\\.jar$")
                (list
                 (list "net.rubygrapefruit"
                       "native-platform-linux-amd64" "0.14")
                 (list "net.rubygrapefruit"
                       "native-platform-linux-amd64-ncurses6" "0.14")))
               (install-artifact
                "net.rubygrapefruit" "native-platform-linux-amd64" "0.14"
                (single-file (assoc-ref inputs "gradle")
                             "native-platform-linux-amd64-0\\.14\\.jar$")
                '())
               (install-artifact
                "net.rubygrapefruit"
                "native-platform-linux-amd64-ncurses6" "0.14"
                (single-file (assoc-ref inputs "gradle")
                             "native-platform-linux-amd64-ncurses6-0\\.14\\.jar$")
                '())
               (install-artifact
                "commons-io" "commons-io" ,(package-version java-commons-io)
                (single-file (assoc-ref inputs "java-commons-io")
                             "commons-io-[0-9.]+\\.jar$")
                '())
               (install-artifact
                "commons-lang" "commons-lang" ,(package-version java-commons-lang)
                (single-file (assoc-ref inputs "java-commons-lang")
                             "commons-lang-[0-9.]+\\.jar$")
                '())
               (install-artifact
                "org.jdom" "jdom2" ,(package-version java-jdom2)
                (single-file (assoc-ref inputs "java-jdom")
                             "jdom-2\\.x-[^-]+\\.jar$")
                '())
               (install-artifact
                "org.ow2.asm" "asm" ,(package-version java-asm-8)
                (single-file (assoc-ref inputs "java-asm") "asm8\\.jar$")
                '())
               (install-artifact
                "org.ow2.asm" "asm-commons" ,(package-version java-asm-8)
                (single-file (assoc-ref inputs "java-asm-commons")
                             "asm-commons8\\.jar$")
                '())
               (install-artifact
                "org.codehaus.plexus" "plexus-utils"
                ,(package-version java-plexus-utils)
                (single-file (assoc-ref inputs "java-plexus-utils")
                             "plexus-utils-[0-9.]+\\.jar$")
                '())
               (install-artifact
                "com.google.protobuf" "protobuf-java"
                ,(package-version java-protobuf-api-2.6.1)
                (string-append (assoc-ref inputs "java-protobuf-api")
                               "/share/java/protobuf.jar")
                '())
               (copy-file
                (string-append (assoc-ref inputs "java-protobuf-api")
                               "/share/java/protobuf-sources.jar")
                (string-append
                 (artifact-base "com.google.protobuf" "protobuf-java"
                                ,(package-version java-protobuf-api-2.6.1))
                 "-sources.jar"))
               (install-artifact
                "org.jetbrains" "annotations" "13.0"
                (string-append (assoc-ref inputs "intellij-annotations")
                               "/share/java/intellij-annotations.jar")
               '())
               (install-artifact
                "javax.inject" "javax.inject"
                ,(package-version java-javax-inject-java6)
                (single-file (assoc-ref inputs "java-javax-inject")
                             "javax.inject-[0-9.]+\\.jar$")
                '()))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://kotlinlang.org/")
    (synopsis "Bootstrap build of the Kotlin Gradle plugin")
    (description
     "This package builds the Kotlin Gradle plugin from Kotlin source and installs
it into a local Maven repository layout for bootstrapping later Kotlin releases.")
    (license license:asl2.0)))

(define kotlin-gradle-plugin-bootstrap-1.1.2
  (kotlin-gradle-plugin-bootstrap-package
   "1.1.2" "09mwnkzzgvbw4wnhdn4byx8wqalsp70v5b8r6glyy3z9zx4ar2v9"
   kotlin-1.1.2-5))

(define kotlin-1.1.3-2
  (release-package-by-inheriting-kotlin-package kotlin-1.1.2-5
    "1.1.3-2" "1ixfiyla4f54z26ml8hkwcfdy14cdn0y0hc66fj62wfbsx57v4vi"
    '()
    #:set-native-inputs (lambda (inherited-inputs)
                          (modify-inputs inherited-inputs
                            (append java-javaslang-2.0.6
                                    java-hawtjni
                                    java-sonatype-aether-connector-wagon-1.13
                                    kotlin-gradle-plugin-bootstrap-1.1.2
                                    gradle-package)))
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,inherited-phases
                      (replace 'set-jdk-variables
                        (lambda* (#:key inputs #:allow-other-keys)
                          (setenv "JDK_16" ,(gexp-input icedtea-7 "jdk"))
                          (setenv "JDK_17" ,(gexp-input icedtea-7 "jdk"))
                          (setenv "JDK_18" ,(gexp-input icedtea-8 "jdk"))
                          (setenv "GRADLE_JAVA_HOME" ,(gexp-input openjdk9 "jdk"))
                          (setenv "KOTLIN_BOOTSTRAP_MAVEN_REPO"
                                  (string-append
                                   (assoc-ref inputs
                                              "kotlin-gradle-plugin-bootstrap")
                                   "/lib/m2"))
                          (setenv "KOTLIN_MAVEN_WAGON_CONNECTOR_JAR"
                                  (car (find-files
                                        (assoc-ref inputs
                                                   "java-sonatype-aether-connector-wagon")
                                        "aether-connector-wagon-.*\\.jar$")))))
                      (add-after 'prepare-dependencies 'prepare-1.1.3-dependencies
                        (lambda* (#:key inputs #:allow-other-keys)
                          (symlink (string-append
                                    (assoc-ref inputs "java-javaslang")
                                    "/share/java/javaslang-2.0.6.jar")
                            "dependencies/javaslang-2.0.6.jar")
                          (symlink (string-append
                                    (assoc-ref inputs "java-hawtjni")
                                    "/lib/m2/org/fusesource/hawtjni/"
                                    "hawtjni-runtime/"
                                    ,(package-version java-hawtjni)
                                    "/hawtjni-runtime-"
                                    ,(package-version java-hawtjni)
                                    ".jar")
                            "dependencies/hawtjni-runtime.jar")
                          (symlink (string-append ,java-args4j
                                                  "/share/java/args4j.jar")
                            "dependencies/closure-compiler-args4j.jar")
                          (symlink (string-append ,java-gson
                                                  "/share/java/gson.jar")
                            "dependencies/closure-compiler-gson.jar")
                          (symlink (string-append
                                    ,java-guava-patched-20
                                    "/lib/m2/com/google/guava/guava/20.0/"
                                    "guava-20.0.jar")
                            "dependencies/closure-compiler-guava.jar")
                          (symlink (string-append ,java-jsr305
                                                  "/share/java/jsr305.jar")
                            "dependencies/closure-compiler-jsr305.jar")
                          (symlink (string-append ,java-protobuf-api-2.5
                                                  "/share/java/protobuf.jar")
                            "dependencies/closure-compiler-protobuf.jar")))
                      (replace 'add-noverify
                        (lambda _
                          (setenv "ANT_OPTS" "-noverify -Xmx2048m")))))))

(define kotlin-gradle-plugin-bootstrap-1.1.3
  (kotlin-gradle-plugin-bootstrap-package
   "1.1.3" "103zqz5nwsk12397l93mk88rdqnf4jf2vgrvpp1gmnlvq7dcn8cv"
   kotlin-1.1.3-2))

(define kotlinx-coroutines-core-0.14.1
  (package
    (name "kotlinx-coroutines-core")
    (version "0.14.1")
    (source
     (origin
       (method url-fetch)
       (uri "https://github.com/Kotlin/kotlinx.coroutines/archive/refs/tags/0.14.tar.gz")
       (file-name (string-append name "-" version ".tar.gz"))
       (sha256
        (base32 "1dng6lw3gc1c6a0pzghz6c7lp9mx3xa2z450715fjzmiblmmna8x"))
       (modules '((guix build utils)))
       (snippet `(for-each delete-file
                            (find-files "." ".*\\.(class|jar|zip)$")))))
    (build-system ant-build-system)
    (native-inputs
     (list kotlin-1.1.3-2))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-13))
             (let* ((classes "build/classes")
                    (kotlin-lib (string-append (assoc-ref inputs "kotlin")
                                               "/lib"))
                    (kotlin-classpath
                     (string-join (find-files kotlin-lib "\\.jar$") ":"))
                    (stdlib (string-append kotlin-lib "/kotlin-stdlib.jar")))
               (mkdir-p classes)
               (apply invoke "java" "-cp" kotlin-classpath
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-reflect"
                      "-jvm-target" "1.6"
                      "-Xcoroutines=enable"
                      "-cp" stdlib
                      "-d" classes
                      (find-files "kotlinx-coroutines-core/src/main/kotlin"
                                  "\\.kt$")))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let ((java (string-append (assoc-ref outputs "out")
                                        "/share/java")))
               (mkdir-p java)
               (invoke "jar" "cf"
                       (string-append java "/kotlinx-coroutines-core-"
                                      ,version ".jar")
                       "-C" "build/classes" ".")
               (symlink (string-append "kotlinx-coroutines-core-"
                                       ,version ".jar")
                        (string-append java
                                       "/kotlinx-coroutines-core.jar")))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://github.com/Kotlin/kotlinx.coroutines")
    (synopsis "Kotlin coroutines core library")
    (description
     "This package builds the core kotlinx.coroutines library from source for
use while bootstrapping Kotlin 1.1.x.")
    (license license:asl2.0)))

(define kotlin-1.1.4-3
  (release-package-by-inheriting-kotlin-package kotlin-1.1.3-2
    "1.1.4-3" "1xlxnngdgbwghgnizmv6n1xfzp2h0nzb1pkl2czwar8wisv6clay"
    '()
    #:set-native-inputs (lambda (inherited-inputs)
                          (modify-inputs inherited-inputs
                            (replace "kotlin" kotlin-1.1.3-2)
                            (replace "kotlin-gradle-plugin-bootstrap"
                                     kotlin-gradle-plugin-bootstrap-1.1.3)
                            (append java-json-org-20160807
                                    kotlinx-coroutines-core-0.14.1)))
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,(remove-phase-operation
                                      'prepare-1.1.3-dependencies
                                      inherited-phases)
                      (add-after 'prepare-dependencies 'prepare-1.1.4-dependencies
                        (lambda* (#:key inputs #:allow-other-keys)
                          (symlink (string-append
                                    (assoc-ref inputs "java-javaslang")
                                    "/share/java/javaslang-2.0.6.jar")
                            "dependencies/javaslang-2.0.6.jar")
                          (symlink (string-append
                                    (assoc-ref inputs "java-hawtjni")
                                    "/lib/m2/org/fusesource/hawtjni/"
                                    "hawtjni-runtime/"
                                    ,(package-version java-hawtjni)
                                    "/hawtjni-runtime-"
                                    ,(package-version java-hawtjni)
                                    ".jar")
                            "dependencies/hawtjni-runtime.jar")
                          (symlink (string-append ,java-args4j
                                                  "/share/java/args4j.jar")
                            "dependencies/closure-compiler-args4j.jar")
                          (symlink (string-append ,java-gson
                                                  "/share/java/gson.jar")
                            "dependencies/closure-compiler-gson.jar")
                          (symlink (string-append
                                    ,java-guava-patched-20
                                    "/lib/m2/com/google/guava/guava/20.0/"
                                    "guava-20.0.jar")
                            "dependencies/closure-compiler-guava.jar")
                          (symlink (string-append ,java-jsr305
                                                  "/share/java/jsr305.jar")
                            "dependencies/closure-compiler-jsr305.jar")
                          (symlink (string-append ,java-protobuf-api-2.5
                                                  "/share/java/protobuf.jar")
                            "dependencies/closure-compiler-protobuf.jar")
                          (symlink (string-append
                                    (assoc-ref inputs "java-json-org")
                                    "/share/java/json-org.jar")
                            "dependencies/json-org.jar")
                          (symlink (string-append
                                    (assoc-ref inputs "kotlinx-coroutines-core")
                                    "/share/java/kotlinx-coroutines-core.jar")
                            "dependencies/kotlinx-coroutines-core.jar")))
                      (add-after 'prepare-1.1.4-dependencies
                          'build-script-runtime-bootstrap
                        (lambda* (#:key inputs #:allow-other-keys)
                          (use-modules (srfi srfi-13))
                          (let* ((classes "build/script-runtime-bootstrap")
                                 (kotlin-lib (string-append
                                              ,(gexp-input kotlin-1.1.3-2)
                                              "/lib"))
                                 (kotlin-classpath
                                  (string-join
                                   (find-files kotlin-lib "\\.jar$") ":")))
                            (mkdir-p classes)
                            (apply invoke "java" "-cp" kotlin-classpath
                                   "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                                   "-no-reflect"
                                   "-Xallow-kotlin-package"
                                   "-jvm-target" "1.6"
                                   "-cp"
                                   (string-append
                                    kotlin-lib "/kotlin-stdlib.jar")
                                   "-d" classes
                                   (find-files "core/script.runtime/src"
                                               "\\.kt$"))
                            (invoke "jar" "cf"
                                    "dependencies/kotlin-script-runtime-bootstrap.jar"
                                    "-C" classes "."))))
	                      (add-after 'build 'install-compiler-embeddable
	                        (lambda* (#:key outputs #:allow-other-keys)
	                          (let* ((lib (string-append (assoc-ref outputs "out")
	                                                     "/lib"))
	                                 (kotlin-classpath
	                                  (string-join
	                                   (find-files lib "\\.jar$") ":"))
	                                 (rules "dist/kotlin-compiler-embeddable.rules")
		                                 (compiler-jar
		                                  "dist/kotlin-compiler-for-maven.jar")
		                                 (embeddable-jar
		                                  "dist/kotlin-compiler-embeddable.jar")
		                                 (metadata-relocated-embeddable-jar
		                                  (string-append
		                                   embeddable-jar
		                                   ".metadata-relocated"))
		                                 (sam-with-receiver-jar
		                                  (string-append
		                                   lib
		                                   "/sam-with-receiver-compiler-plugin.jar"))
		                                 (relocated-sam-with-receiver-jar
		                                  "dist/kotlin-sam-with-receiver-compiler-plugin.jar")
		                                 (metadata-relocated-sam-with-receiver-jar
		                                  (string-append
		                                   relocated-sam-with-receiver-jar
		                                   ".metadata-relocated"))
		                                 (metadata-relocator
		                                  "dist/relocate-kotlin-metadata.kts"))
		                            (define (relocate-jar input output)
		                              (invoke "java" "-jar" "dependencies/jarjar.jar"
		                                      "process" rules input output))
		                            (define (relocate-kotlin-metadata input
		                                                              output)
		                              (invoke "java" "-cp" kotlin-classpath
		                                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
		                                      "-cp" kotlin-classpath
		                                      "-script" metadata-relocator
		                                      input output))
	                            (mkdir-p lib)
	                            (call-with-output-file rules
	                              (lambda (port)
	                                (display
	                                 (string-append
	                                  "rule com.intellij.** org.jetbrains.kotlin.com.intellij.@1\n"
	                                  "rule com.google.** org.jetbrains.kotlin.com.google.@1\n"
	                                  "rule org.apache.** org.jetbrains.kotlin.org.apache.@1\n"
	                                  "rule org.jdom.** org.jetbrains.kotlin.org.jdom.@1\n"
	                                  "rule org.fusesource.** org.jetbrains.kotlin.org.fusesource.@1\n"
	                                  "rule org.picocontainer.** org.jetbrains.kotlin.org.picocontainer.@1\n"
	                                  "rule jline.** org.jetbrains.kotlin.jline.@1\n"
	                                  "rule gnu.** org.jetbrains.kotlin.gnu.@1\n"
	                                  "rule javax.inject.** org.jetbrains.kotlin.javax.inject.@1\n"
		                                  "rule kotlinx.coroutines.** org.jetbrains.kotlin.kotlinx.coroutines.@1\n")
		                                 port)))
		                            (call-with-output-file metadata-relocator
		                              (lambda (port)
		                                (display
		                                 (string-append
		                                  "import org.jetbrains.org.objectweb.asm.*\n"
		                                  "import java.io.BufferedOutputStream\n"
		                                  "import java.io.File\n"
		                                  "import java.io.FileOutputStream\n"
		                                  "import java.util.jar.JarFile\n"
		                                  "import java.util.zip.ZipEntry\n"
		                                  "import java.util.zip.ZipOutputStream\n"
		                                  "\n"
		                                  "fun main(args: Array<String>) {\n"
		                                  "    if (args.size != 2) {\n"
		                                  "        error(\"Usage: kotlinc -script relocate-kotlin-metadata.kts <path-to-in-jar> <path-to-out-jar>\")\n"
		                                  "    }\n"
		                                  "\n"
		                                  "    val relocations = listOf(\n"
		                                  "        \"com.intellij\" to \"org.jetbrains.kotlin.com.intellij\",\n"
		                                  "        \"com.google\" to \"org.jetbrains.kotlin.com.google\",\n"
		                                  "        \"org.apache\" to \"org.jetbrains.kotlin.org.apache\",\n"
		                                  "        \"org.jdom\" to \"org.jetbrains.kotlin.org.jdom\",\n"
		                                  "        \"org.fusesource\" to \"org.jetbrains.kotlin.org.fusesource\",\n"
		                                  "        \"org.picocontainer\" to \"org.jetbrains.kotlin.org.picocontainer\",\n"
		                                  "        \"jline\" to \"org.jetbrains.kotlin.jline\",\n"
		                                  "        \"gnu\" to \"org.jetbrains.kotlin.gnu\",\n"
		                                  "        \"javax.inject\" to \"org.jetbrains.kotlin.javax.inject\",\n"
		                                  "        \"kotlinx.coroutines\" to \"org.jetbrains.kotlin.kotlinx.coroutines\")\n"
		                                  "\n"
		                                  "    fun relocateString(value: String): String {\n"
		                                  "        var result = value\n"
		                                  "        for ((from, to) in relocations) {\n"
		                                  "            val fromPath = from.replace('.', '/')\n"
		                                  "            val toPath = to.replace('.', '/')\n"
		                                  "            result = result.replace(Regex(\"(?<!org/jetbrains/kotlin/)\" + Regex.escape(fromPath)), toPath)\n"
		                                  "            result = result.replace(Regex(\"(?<!org\\\\.jetbrains\\\\.kotlin\\\\.)\" + Regex.escape(from)), to)\n"
		                                  "        }\n"
		                                  "        return result\n"
		                                  "    }\n"
		                                  "\n"
		                                  "    fun transform(entryName: String, bytes: ByteArray): ByteArray {\n"
		                                  "        if (!entryName.endsWith(\".class\")) return bytes\n"
		                                  "        var changed = false\n"
		                                  "        val classWriter = ClassWriter(0)\n"
		                                  "        val classVisitor = object : ClassVisitor(Opcodes.ASM5, classWriter) {\n"
		                                  "            override fun visitAnnotation(desc: String, visible: Boolean): AnnotationVisitor? {\n"
		                                  "                val visitor = super.visitAnnotation(desc, visible)\n"
		                                  "                if (desc != \"Lkotlin/Metadata;\" || visitor == null) return visitor\n"
		                                  "                return object : AnnotationVisitor(Opcodes.ASM5, visitor) {\n"
		                                  "                    fun relocateValue(value: Any?): Any? {\n"
		                                  "                        if (value !is String) return value\n"
		                                  "                        val relocated = relocateString(value)\n"
		                                  "                        if (relocated != value) changed = true\n"
		                                  "                        return relocated\n"
		                                  "                    }\n"
		                                  "                    override fun visit(name: String?, value: Any?) {\n"
		                                  "                        super.visit(name, relocateValue(value))\n"
		                                  "                    }\n"
		                                  "                    override fun visitArray(name: String?): AnnotationVisitor? {\n"
		                                  "                        val arrayVisitor = super.visitArray(name) ?: return null\n"
		                                  "                        if (name == \"d1\") return arrayVisitor\n"
		                                  "                        return object : AnnotationVisitor(Opcodes.ASM5, arrayVisitor) {\n"
		                                  "                            override fun visit(name: String?, value: Any?) {\n"
		                                  "                                super.visit(name, relocateValue(value))\n"
		                                  "                            }\n"
		                                  "                        }\n"
		                                  "                    }\n"
		                                  "                }\n"
		                                  "            }\n"
		                                  "        }\n"
		                                  "        ClassReader(bytes).accept(classVisitor, 0)\n"
		                                  "        return if (changed) classWriter.toByteArray() else bytes\n"
		                                  "    }\n"
		                                  "\n"
		                                  "    val inFile = File(args[0])\n"
		                                  "    val outFile = File(args[1])\n"
		                                  "    println(\"Relocating Kotlin metadata in $inFile\")\n"
		                                  "    ZipOutputStream(BufferedOutputStream(FileOutputStream(outFile))).use { outJar ->\n"
		                                  "        JarFile(inFile).use { inJar ->\n"
		                                  "            for (entry in inJar.entries()) {\n"
		                                  "                val inBytes = inJar.getInputStream(entry).readBytes()\n"
		                                  "                val outBytes = transform(entry.name, inBytes)\n"
		                                  "                val outEntry = ZipEntry(entry.name)\n"
		                                  "                outEntry.time = entry.time\n"
		                                  "                outJar.putNextEntry(outEntry)\n"
		                                  "                outJar.write(outBytes)\n"
		                                  "                outJar.closeEntry()\n"
		                                  "            }\n"
		                                  "        }\n"
		                                  "    }\n"
		                                  "    println(\"Output written to $outFile\")\n"
		                                  "}\n"
		                                  "\n"
		                                  "main(args)\n")
		                                 port)))
		                            (relocate-jar compiler-jar embeddable-jar)
		                            (relocate-kotlin-metadata
		                             embeddable-jar
		                             metadata-relocated-embeddable-jar)
		                            (relocate-jar sam-with-receiver-jar
		                                          relocated-sam-with-receiver-jar)
		                            (relocate-kotlin-metadata
		                             relocated-sam-with-receiver-jar
		                             metadata-relocated-sam-with-receiver-jar)
		                            (copy-file
		                             metadata-relocated-embeddable-jar
		                             (string-append
		                              lib "/kotlin-compiler-embeddable.jar"))
		                            (copy-file
		                             metadata-relocated-sam-with-receiver-jar
		                             (string-append
		                              lib "/kotlin-sam-with-receiver-compiler-plugin.jar")))))
                      (replace 'add-noverify
                        (lambda _
                          (setenv "ANT_OPTS" "-noverify -Xmx2048m")))))))

(load "gradle.scm")

(define (groovy-plugin-for-gradle-4.2.1 plugin jar-name dependencies)
  (package
    (inherit plugin)
    (native-inputs
     (modify-inputs (package-native-inputs plugin)
       (delete "groovy")
       (replace "gradle" gradle-4.2.1)))
    (arguments
     (substitute-keyword-arguments (package-arguments plugin)
       ((#:jdk _) icedtea-8)
       ((#:phases phases)
        #~(modify-phases #$(sexp->gexp phases)
            (delete 'configure)
            (replace 'build
              (lambda* (#:key inputs #:allow-other-keys)
                (let* ((gradle (assoc-ref inputs "gradle"))
                       (classes "build/classes")
                       (classpath
                        (string-join
                         (append
                          (find-files (string-append gradle "/lib") "\\.jar$")
                          (apply append
                                 (map (lambda (dependency)
                                        (find-files (assoc-ref inputs dependency)
                                                    "\\.jar$"))
                                      '#$dependencies)))
                         ":"))
                       (compiler-classpath
                        (string-join
                         (list (string-append gradle "/lib/groovy-all-2.4.12.jar")
                               (string-append gradle "/lib/plugins/commons-cli-1.4.jar")
                               (string-append (assoc-ref inputs "jdk")
                                              "/lib/tools.jar"))
                         ":")))
                  (mkdir-p classes)
                  (apply invoke "java" "-cp" compiler-classpath
                         "org.codehaus.groovy.tools.FileSystemCompiler"
                         "-cp" classpath "-j" "-d" classes
                         (find-files "src/main/groovy" "\\.(groovy|java)$"))
                  (copy-recursively "src/main/resources" classes)
                  (invoke "jar" "cf" #$jar-name "-C" classes "."))))))))))

(define kotlin-gradle-plugin-bootstrap-1.1.3/gradle-4.2.1
  (let* ((shadow
          (groovy-plugin-for-gradle-4.2.1
           gradle-shadow-plugin-1-2-4 "build/shadow.jar"
           '("java-asm" "java-asm-commons" "java-commons-io" "java-jdom"
             "java-javax-inject" "java-plexus-utils")))
         (node-0.11
          (groovy-plugin-for-gradle-4.2.1
           gradle-node-plugin-0-11 "build/gradle-node-plugin.jar" '()))
         (node-1.2.0
          (groovy-plugin-for-gradle-4.2.1
           gradle-node-plugin-1-2-0 "build/gradle-node-plugin.jar" '()))
         (karma
          (groovy-plugin-for-gradle-4.2.1
           gradle-karma-plugin-1-4-4 "build/karma.jar" '("gradle-node-plugin-0.11"))))
    (package
      (inherit kotlin-gradle-plugin-bootstrap-1.1.3)
      (native-inputs
       (modify-inputs (package-native-inputs kotlin-gradle-plugin-bootstrap-1.1.3)
         (replace "gradle-shadow-plugin" shadow)
         (replace "gradle-node-plugin-0.11" node-0.11)
         (replace "gradle-node-plugin-1.2.0" node-1.2.0)
         (replace "gradle-karma-plugin"
           (package
             (inherit karma)
             (native-inputs (modify-inputs (package-native-inputs karma)
                              (replace "gradle-node-plugin-0.11" node-0.11))))))))))

(define kotlin-1.1.51-source
  (release-package-by-inheriting-kotlin-package kotlin-1.1.4-3
    "1.1.51" "10yykkkg44vrw360rsj99p7hwyjyx38vl9gj77bsypa2ch014zfi"
    '("patches/kotlin-1.1.51-remove-k2js.patch")
    #:bootstrap-package kotlin-1.1.4-3
    #:name "kotlin-source"
    #:set-native-inputs (lambda (inherited-inputs)
                          (modify-inputs inherited-inputs
                            (append java-jline-reader
                                    java-jline-terminal
                                    java-hawtjni
                                    java-json-org-20160807
                                    java-streamex-0.6.2
                                    java-sonatype-aether-connector-wagon-1.13
                                    kotlin-gradle-plugin-bootstrap-1.1.3/gradle-4.2.1
                                    gradle-4.2.1)))
    #:set-phases (lambda (inherited-phases)
                   ;; The inherited phase embeds native-platform 0.10 as a
                   ;; package object.  Remove it before wrapping phases, or it
                   ;; still enters this derivation even if the phase is
                   ;; replaced later.
                   `(modify-phases ,(remove-phase-operation
                                      'prepare-idea-libs-native-platform
                                      inherited-phases)
                      (replace 'configure
                        (lambda* (#:key inputs #:allow-other-keys)
                          ;; build.xml declares the classpath for each task.
                          ;; Gradle's runtime jars must stay out of Ant's launcher.
                          (setenv "JAVA_HOME" (assoc-ref inputs "jdk"))
                          (unsetenv "CLASSPATH")))
                      (replace 'prepare-idea-lib-asm
                        (lambda _
                          (mkdir-p "ideaSDK/lib")
                          (symlink ,(file-append
                                     java-jetbrains-asm-6
                                     "/lib/m2/org/ow2/asm/asm/"
                                     (package-version java-jetbrains-asm-6)
                                     "/asm-" (package-version java-jetbrains-asm-6)
                                     ".jar")
                                   "ideaSDK/lib/asm-all.jar")))
                      (replace 'set-jdk-variables
                        (lambda* (#:key inputs #:allow-other-keys)
                          (setenv "JDK_16" ,(gexp-input icedtea-7 "jdk"))
                          (setenv "JDK_17" ,(gexp-input icedtea-7 "jdk"))
                          (setenv "JDK_18" ,(gexp-input icedtea-8 "jdk"))
                          (setenv "GRADLE_JAVA_HOME" ,(gexp-input openjdk9 "jdk"))
                          (setenv "KOTLIN_BOOTSTRAP_MAVEN_REPO"
                                  (string-append
                                   (assoc-ref inputs
                                              "kotlin-gradle-plugin-bootstrap")
                                   "/lib/m2"))
                          (setenv "KOTLIN_MAVEN_WAGON_CONNECTOR_JAR"
                                  (car (find-files
                                        (assoc-ref inputs
                                                   "java-sonatype-aether-connector-wagon")
                                        "aether-connector-wagon-.*\\.jar$")))))
                      (add-after 'prepare-dependencies 'prepare-1.1.51-dependencies
                        (lambda* (#:key inputs #:allow-other-keys)
                          (mkdir-p "dependencies/jline3")
                          (symlink (string-append
                                    (assoc-ref inputs "java-jline-reader")
                                    "/share/java/jline-reader.jar")
                            "dependencies/jline3/jline-reader.jar")
                          (symlink (string-append
                                    (assoc-ref inputs "java-jline-terminal")
                                    "/share/java/jline-terminal.jar")
                            "dependencies/jline3/jline-terminal.jar")))
                      (add-after 'prepare-idea-libs 'prepare-idea-libs-native-platform
                        (lambda* (#:key inputs #:allow-other-keys)
                          (let ((native-platform-jars
                                 (find-files (assoc-ref inputs "gradle")
                                             "native-platform-0\\.14\\.jar$")))
                            (unless (= 1 (length native-platform-jars))
                              (throw 'no-or-multiple-jars-found
                                     "native-platform-0.14.jar"))
                            (symlink (car native-platform-jars)
                                     "dependencies/native-platform-uberjar.jar"))))
                      (add-after 'prepare-idea-core-libs-2 'prepare-1.1.51-idea-core-libs
                        (lambda* (#:key inputs #:allow-other-keys)
                          (symlink (string-append
                                    (assoc-ref inputs "java-streamex")
                                    "/share/java/streamex-0.6.2.jar")
                            "ideaSDK/core/streamex-0.6.2.jar")))
                      (add-after 'build 'install-compiler-embeddable
                        (lambda* (#:key outputs #:allow-other-keys)
                          (let ((lib (string-append (assoc-ref outputs "out")
                                                    "/lib")))
                            (mkdir-p lib)
                            (copy-file
                             "dist/kotlin-compiler-for-maven.jar"
                             (string-append
                              lib "/kotlin-compiler-embeddable.jar"))
                            (copy-file
                             (string-append
                              lib "/sam-with-receiver-compiler-plugin.jar")
                             (string-append
                              lib "/kotlin-sam-with-receiver-compiler-plugin.jar")))))))))

(define kotlin-gradle-plugin-bootstrap-1.1.51
  (kotlin-gradle-plugin-bootstrap-package
   "1.1.51" "10yykkkg44vrw360rsj99p7hwyjyx38vl9gj77bsypa2ch014zfi"
   kotlin-1.1.51-source
   #:sam-with-receiver? #t))

(define kotlin-1.1.51
  (package
    (inherit kotlin-1.1.51-source)
    (build-system trivial-build-system)
    (native-inputs
     (list kotlin-1.1.51-source kotlin-gradle-plugin-bootstrap-1.1.51))
    (arguments
     (list #:modules '((guix build utils))
           #:builder
           #~(begin
               (use-modules (guix build utils))
               (copy-recursively #$kotlin-1.1.51-source #$output)
               (symlink
                (string-append #$kotlin-gradle-plugin-bootstrap-1.1.51 "/lib/m2")
                (string-append #$output "/lib/m2")))))))

(define gradle-kotlin-dsl-0.12.3
  (package
    (name "gradle-kotlin-dsl")
    (version "0.12.3")
    (source
     (origin
       (method url-fetch)
       (uri "https://github.com/gradle/kotlin-dsl/archive/refs/tags/v0.12.3.tar.gz")
       (sha256
        (base32 "1mhwlqfakm445r6r0bnf1zjnbddgx9dapb3nglvfi7lzwix7vxzp"))
       (patches '("patches/gradle-kotlin-dsl-0.12.3-unshaded-kotlin-compiler.patch"))
       (modules '((guix build utils)))
       (snippet '(begin
                   (for-each delete-file
                             (find-files "." ".*\\.(class|jar|zip)$"))
                   #t))))
    (build-system ant-build-system)
    (native-inputs
     (list gradle-package
           groovy
           intellij-annotations-172
           kotlin-1.1.51))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (use-modules (srfi srfi-1)
                          (srfi srfi-13))
             (let* ((classes "build/classes")
                    (generated "build/generated")
                    (jars "build/jars")
                    (kotlin-lib (string-append (assoc-ref inputs "kotlin")
                                               "/lib"))
                    (compiler-embeddable-jar
                     (string-append kotlin-lib
                                    "/kotlin-compiler-embeddable.jar"))
                    (sam-with-receiver-jar
                     (string-append
                      kotlin-lib
                      "/kotlin-sam-with-receiver-compiler-plugin.jar"))
                    (kotlin-classpath
                     (string-join (find-files kotlin-lib "\\.jar$") ":"))
                    (classpath
                     (string-join
                      (append (find-files (assoc-ref inputs "gradle") "\\.jar$")
                              (find-files (assoc-ref inputs "groovy") "\\.jar$")
                              (find-files kotlin-lib "\\.jar$")
                              (find-files (assoc-ref inputs "intellij-annotations")
                                          "\\.jar$")
                              (list compiler-embeddable-jar
                                    sam-with-receiver-jar))
                      ":")))
               (define (compile-kotlin output . source-directories)
                 (mkdir-p output)
                 (let ((sources (append-map
                                 (lambda (directory)
                                   (find-files directory "\\.kt$"))
                                 source-directories)))
                   (apply invoke "java" "-cp" kotlin-classpath
                          "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                          "-no-stdlib" "-no-reflect"
                          "-Xskip-runtime-version-check"
                          "-Xjsr305=strict"
                          "-Xcoroutines=enable"
                          "-cp" classpath
                          "-d" output
                          sources)))
               (define (make-jar jar-name classes-directory)
                 (invoke "jar" "cf" (string-append jars "/" jar-name)
                         "-C" classes-directory "."))
               (define (copy-resources source target)
                 (when (file-exists? source)
                   (copy-recursively source target)))
               (define (write-kotlin-dependency-extensions)
                 (let ((output (string-append
                                generated
                                "/org/gradle/kotlin/dsl/"
                                "KotlinDependencyExtensions.kt")))
                   (mkdir-p (dirname output))
                   (call-with-output-file output
                     (lambda (port)
                       (format port
                               "package org.gradle.kotlin.dsl~%~
~%~
import org.gradle.api.artifacts.dsl.DependencyHandler~%~
import org.gradle.api.artifacts.dsl.RepositoryHandler~%~
import org.gradle.api.artifacts.repositories.ArtifactRepository~%~
import org.gradle.plugin.use.PluginDependenciesSpec~%~
import org.gradle.plugin.use.PluginDependencySpec~%~
~%~
val embeddedKotlinVersion = \"1.1.51\"~%~
~%~
@Deprecated(\"Will be removed in 1.0\")~%~
fun RepositoryHandler.gradleScriptKotlin(): ArtifactRepository =~%~
    maven { it.setUrl(\"https://repo.gradle.org/gradle/repo\") }~%~
~%~
fun DependencyHandler.embeddedKotlin(module: String): Any =~%~
    kotlin(module, embeddedKotlinVersion)~%~
~%~
fun DependencyHandler.kotlin(module: String, version: String? = null): Any =~%~
    \"org.jetbrains.kotlin:kotlin-$module${version?.let { \":$it\" } ?: \"\"}\"~%~
~%~
@Deprecated(\"Will be removed in 1.0\", ReplaceWith(\"kotlin(module, version)\"))~%~
fun DependencyHandler.kotlinModule(module: String, version: String? = null): Any =~%~
    kotlin(module, version)~%~
~%~
fun PluginDependenciesSpec.kotlin(module: String): PluginDependencySpec =~%~
    id(\"org.jetbrains.kotlin.$module\")~%~
~%~
val PluginDependenciesSpec.`embedded-kotlin`: PluginDependencySpec~%~
    get() = id(\"org.gradle.kotlin.embedded-kotlin\") version \"0.12.0\"~%~
~%~
val PluginDependenciesSpec.`kotlin-dsl`: PluginDependencySpec~%~
    get() = id(\"org.gradle.kotlin.kotlin-dsl\") version \"0.12.0\"~%")))))
               (mkdir-p jars)
               (mkdir-p generated)
               (compile-kotlin (string-append classes "/tooling-models")
                               "tooling-models/src/main/kotlin")
               (make-jar "gradle-kotlin-dsl-tooling-models-0.12.3.jar"
                         (string-append classes "/tooling-models"))
               (set! classpath
                     (string-append
                      classpath
                      ":build/jars/gradle-kotlin-dsl-tooling-models-0.12.3.jar"))
               (write-kotlin-dependency-extensions)
               (compile-kotlin (string-append classes "/provider")
                               "provider/src/main/kotlin"
                               generated)
               (copy-resources "provider/src/main/resources"
                               (string-append classes "/provider"))
               (call-with-output-file
                   (string-append classes
                                  "/provider/gradle-kotlin-dsl-classpath.properties")
                 (lambda (port)
                   (display
                    (string-append
                     "projects=\n"
                     "runtime=gradle-kotlin-dsl-tooling-models-0.12.3.jar,"
                     "kotlin-stdlib-1.1.51.jar,"
                     "kotlin-reflect-1.1.51.jar,"
                     "kotlin-script-runtime-1.1.51.jar,"
                     "kotlin-compiler-embeddable-1.1.51.jar,"
                     "kotlin-sam-with-receiver-compiler-plugin-1.1.51.jar,"
                     "annotations-13.0.jar\n")
                    port)))
               (make-jar "gradle-kotlin-dsl-0.12.3.jar"
                         (string-append classes "/provider"))
               (set! classpath
                     (string-append
                      classpath ":build/jars/gradle-kotlin-dsl-0.12.3.jar"))
               (compile-kotlin (string-append classes "/tooling-builders")
                               "tooling-builders/src/main/kotlin")
               (copy-resources "tooling-builders/src/main/resources"
                               (string-append classes "/tooling-builders"))
               (call-with-output-file
                   (string-append
                    classes
                    "/tooling-builders/"
                    "gradle-kotlin-dsl-tooling-builders-classpath.properties")
                 (lambda (port)
                   (display
                    (string-append "projects=gradle-kotlin-dsl\n"
                                   "runtime=gradle-kotlin-dsl-tooling-models-0.12.3.jar\n")
                    port)))
               (make-jar "gradle-kotlin-dsl-tooling-builders-0.12.3.jar"
                         (string-append classes "/tooling-builders"))
               (call-with-output-file
                   (string-append
                    classes
                    "/tooling-models/"
                    "gradle-kotlin-dsl-tooling-models-classpath.properties")
                 (lambda (port)
                   (display "projects=\nruntime=\n" port)))
               (make-jar "gradle-kotlin-dsl-tooling-models-0.12.3.jar"
                         (string-append classes "/tooling-models")))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let ((lib (string-append (assoc-ref outputs "out") "/lib")))
               (mkdir-p lib)
               (for-each
                (lambda (jar)
                  (copy-file (string-append "build/jars/" jar)
                             (string-append lib "/" jar)))
                '("gradle-kotlin-dsl-0.12.3.jar"
                  "gradle-kotlin-dsl-tooling-builders-0.12.3.jar"
                  "gradle-kotlin-dsl-tooling-models-0.12.3.jar")))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://github.com/gradle/kotlin-dsl")
    (synopsis "Gradle Kotlin DSL runtime")
    (description
     "This package builds the Gradle Kotlin DSL runtime modules from source.")
    (license license:asl2.0)))

(define gradle-kotlin-dsl-plugins-0.12.0
  (package
    (name "gradle-kotlin-dsl-plugins")
    (version "0.12.0")
    (source
     (origin
       (method url-fetch)
       (uri "https://github.com/gradle/kotlin-dsl/archive/refs/tags/v0.12.0.tar.gz")
       (sha256
        (base32 "1rin89f9v9iaxihn2z0r3jhlw32fr1rai1sx2gsavvri9cahnbny"))))
    (build-system ant-build-system)
    (native-inputs (list gradle-package gradle-kotlin-dsl-0.12.3 kotlin-1.1.51))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (define (kotlin-jar name)
               (string-append (assoc-ref inputs "kotlin") "/lib/" name ".jar"))
             (define (kotlin-artifact name)
               (string-append (assoc-ref inputs "kotlin")
                              "/lib/m2/org/jetbrains/kotlin/" name
                              "/1.1.51/" name "-1.1.51.jar"))
             (let* ((stdlib (kotlin-jar "kotlin-stdlib"))
                    (reflect (kotlin-jar "kotlin-reflect"))
                    (compiler-classpath
                     (string-join (list (kotlin-jar "kotlin-compiler") stdlib reflect
                                        (kotlin-jar "kotlin-script-runtime"))
                                  ":"))
                    (classpath
                     (string-join
                      (append (find-files (string-append (assoc-ref inputs "gradle")
                                                         "/lib") "\\.jar$")
                              (find-files (assoc-ref inputs "gradle-kotlin-dsl") "\\.jar$")
                              (list stdlib reflect (kotlin-jar "annotations-13.0")
                                    (kotlin-artifact "kotlin-gradle-plugin")
                                    (kotlin-artifact "kotlin-sam-with-receiver")))
                      ":"))
                    (descriptors "classes/META-INF/gradle-plugins"))
               (apply invoke "java" "-cp" compiler-classpath
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect" "-cp" classpath "-d" "classes"
                      (find-files "plugins/src/main/kotlin" "\\.kt$"))
               (mkdir-p descriptors)
               (for-each
                (lambda (plugin)
                  (call-with-output-file
                      (string-append descriptors "/" (car plugin) ".properties")
                    (lambda (port)
                      (format port "implementation-class=org.gradle.kotlin.dsl.plugins.~a~%"
                              (cdr plugin)))))
                '(("org.gradle.kotlin.kotlin-dsl" . "dsl.KotlinDslPlugin")
                  ("org.gradle.kotlin.embedded-kotlin" . "embedded.EmbeddedKotlinPlugin")))
               (invoke "jar" "cf" "gradle-kotlin-dsl-plugins-0.12.0.jar" "-C" "classes" "."))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let ((repo (string-append (assoc-ref outputs "out") "/lib/m2"))
                   (group "org.gradle.kotlin")
                   (artifact "gradle-kotlin-dsl-plugins")
                   (version "0.12.0"))
               (define (publish group artifact packaging dependencies)
                 (let ((directory
                        (string-append repo "/" (string-map
                                                (lambda (c) (if (char=? c #\.) #\/ c))
                                                group)
                                       "/" artifact "/" version)))
                   (mkdir-p directory)
                   (call-with-output-file
                       (string-append directory "/" artifact "-" version ".pom")
                     (lambda (port)
                       (format port "<project xmlns=\"http://maven.apache.org/POM/4.0.0\">~%  <modelVersion>4.0.0</modelVersion>~%  <groupId>~a</groupId>~%  <artifactId>~a</artifactId>~%  <version>~a</version>~%  <packaging>~a</packaging>~%  <dependencies>~%"
                               group artifact version packaging)
                       (for-each
                        (lambda (dependency)
                          (apply format port "    <dependency><groupId>~a</groupId><artifactId>~a</artifactId><version>~a</version></dependency>~%"
                                 dependency))
                        dependencies)
                       (display "  </dependencies>\n</project>\n" port)))
                   directory))
               (install-file
                "gradle-kotlin-dsl-plugins-0.12.0.jar"
                (publish group artifact "jar"
                         '(("org.jetbrains.kotlin" "kotlin-gradle-plugin" "1.1.51")
                           ("org.jetbrains.kotlin" "kotlin-stdlib" "1.1.51")
                           ("org.jetbrains.kotlin" "kotlin-sam-with-receiver" "1.1.51"))))
               (for-each
                (lambda (id)
                  (publish id (string-append id ".gradle.plugin") "pom"
                           (list (list group artifact version))))
                '("org.gradle.kotlin.kotlin-dsl" "org.gradle.kotlin.embedded-kotlin"))))))))
    (home-page "https://github.com/gradle/kotlin-dsl")
    (synopsis "Gradle Kotlin DSL plugins for Kotlin 1.1.51")
    (description "Gradle Kotlin DSL and embedded Kotlin plugins for offline bootstrapping.")
    (license license:asl2.0)))

(define gradle-package-with-kotlin-dsl
  (package
    (inherit gradle-package)
    (name "gradle-with-kotlin-dsl")
    (source #f)
    (build-system trivial-build-system)
    (native-inputs
     (list gradle-package
           gradle-kotlin-dsl-0.12.3
           intellij-annotations-172
           kotlin-1.1.51))
    (arguments
     `(#:modules ((guix build utils))
       #:builder
       (begin
         (use-modules (guix build utils))
         (let* ((out (assoc-ref %outputs "out"))
                (gradle (assoc-ref %build-inputs "gradle"))
                (gradle-kotlin-dsl
                 (assoc-ref %build-inputs "gradle-kotlin-dsl"))
                (kotlin (assoc-ref %build-inputs "kotlin"))
                (annotations (assoc-ref %build-inputs
                                        "intellij-annotations"))
                (lib (string-append out "/lib")))
           (copy-recursively gradle out)
           (for-each
            (lambda (jar)
              (copy-file (string-append gradle-kotlin-dsl "/lib/" jar)
                         (string-append lib "/" jar)))
            '("gradle-kotlin-dsl-0.12.3.jar"
              "gradle-kotlin-dsl-tooling-builders-0.12.3.jar"
              "gradle-kotlin-dsl-tooling-models-0.12.3.jar"))
           (copy-file (string-append kotlin "/lib/kotlin-stdlib.jar")
                      (string-append lib "/kotlin-stdlib-1.1.51.jar"))
           (copy-file (string-append kotlin "/lib/kotlin-reflect.jar")
                      (string-append lib "/kotlin-reflect-1.1.51.jar"))
           (copy-file (string-append kotlin "/lib/kotlin-script-runtime.jar")
                      (string-append lib "/kotlin-script-runtime-1.1.51.jar"))
           (copy-file (string-append
                       kotlin "/lib/kotlin-compiler-embeddable.jar")
                      (string-append
                       lib "/kotlin-compiler-embeddable-1.1.51.jar"))
           (copy-file (string-append
                       kotlin
                       "/lib/kotlin-sam-with-receiver-compiler-plugin.jar")
                      (string-append
                       lib
                       "/kotlin-sam-with-receiver-compiler-plugin-1.1.51.jar"))
           (copy-file (string-append annotations
                                     "/share/java/intellij-annotations.jar")
                      (string-append lib "/annotations-13.0.jar"))))))
    (home-page (package-home-page gradle-package))
    (synopsis "Gradle with Kotlin DSL support")
    (description
     "This package adds source-built Gradle Kotlin DSL runtime modules to the
bootstrapped Gradle distribution.")))

(load "plugin-publish.scm")

;; Kotlin 1.1.60's JPS sources use compiler APIs introduced in 1.1.60.
;; Build this compiler-only stage with the already available complete 1.1.51
;; distribution.  The compiler-only output is retained because IntelliJ's JPS
;; plugin must be compiled before the complete 1.1.60 distribution.
;; before constructing IntelliJ's JPS plugin.
(define kotlin-1.1.60-compiler
  (release-package-by-inheriting-kotlin-package
   kotlin-1.1.51-source
   "1.1.60"
   "0il3b3bh24cvj06ajarlxi67x622zlhs3aw3d0x5sjiixasj6lh1"
   '()
   #:bootstrap-package kotlin-1.1.51
   #:name "kotlin-compiler"
   #:set-native-inputs
   (lambda (inherited-inputs)
     (modify-inputs inherited-inputs
       (delete "gradle" "kotlin-gradle-plugin-bootstrap")
       (append java-javaslang-2.0.6 kotlinx-coroutines-core-0.14.1
               kotlinx-coroutines-jdk8-0.14.1
               (@@ (gradle) java-native-platform-0.14))))
   #:set-phases
   (lambda (inherited-phases)
     `(modify-phases
        ,(remove-phase-operation
          'prepare-idea-libs-native-platform
          inherited-phases)
        (replace 'set-jdk-variables
          (lambda* (#:key inputs #:allow-other-keys)
            (setenv "JDK_16" ,(gexp-input icedtea-7 "jdk"))
            (setenv "JDK_17" ,(gexp-input icedtea-7 "jdk"))
            (setenv "JDK_18" ,(gexp-input icedtea-8 "jdk"))
            (setenv "GRADLE_JAVA_HOME" ,(gexp-input openjdk9 "jdk"))
            (setenv "KOTLIN_BOOTSTRAP_MAVEN_REPO"
                    (string-append ,kotlin-1.1.51 "/lib/m2"))
            (setenv "KOTLIN_MAVEN_WAGON_CONNECTOR_JAR"
                    (car (find-files
                          (assoc-ref inputs
                                     "java-sonatype-aether-connector-wagon")
                          "aether-connector-wagon-.*\\.jar$")))))
        (add-after 'prepare-idea-libs 'prepare-idea-libs-native-platform
          (lambda* (#:key inputs #:allow-other-keys)
            (let ((native-platform-jars
                   (find-files (assoc-ref inputs "java-native-plafform")
                               "native-platform-0\\.14\\.jar$")))
              (unless (= 1 (length native-platform-jars))
                (throw 'no-or-multiple-jars-found
                       "native-platform-0.14.jar"))
              (symlink (car native-platform-jars)
                       "dependencies/native-platform-uberjar.jar"))))
        (add-before 'build 'compiler-only-build
          (lambda _
            ;; The upstream dist target also builds the Gradle Kotlin DSL
            ;; runtime.  That belongs to the full Kotlin package and would
            ;; reintroduce the Gradle bootstrap while building this compiler
            ;; stage.
            (substitute* "build.xml"
              (("depends=\\\"gradle-runtime,mock-runtime-for-test\\\""
                _)
               "depends=\"mock-runtime-for-test\""))))
        (add-before 'build 'remove-compiler-runtime-target
          (lambda _
            ;; Keep the daemon and compiler-client artifacts.  JPS and the
            ;; Gradle plugin compile against their public client APIs.
            (substitute* "build.xml"
              (("depends=\"clean,init,prepare-dist,preloader,runner,serialize-builtins,compiler-fork,compiler-sources,ant-tools,runtime,other-artifacts\""
                _)
               "depends=\"clean,init,prepare-dist,preloader,runner,serialize-builtins,compiler-fork,compiler-sources,ant-tools,daemon-client,compiler-client-embeddable\""))))
        (delete 'install-compiler-embeddable)
        (add-after 'build 'install-compiler-only
          (lambda* (#:key inputs outputs #:allow-other-keys)
            (let ((lib (string-append (assoc-ref outputs "out") "/lib")))
              (mkdir-p lib)
              (copy-file "dist/kotlin-compiler-for-maven.jar"
                         (string-append lib "/kotlin-compiler-embeddable.jar"))
              (copy-file
               (string-append (assoc-ref inputs "intellij-annotations")
                              "/share/java/intellij-annotations.jar")
               (string-append lib "/annotations-13.0.jar")))))
        (add-after 'prepare-1.1.51-dependencies
                   'prepare-1.1.60-compiler-dependencies
          (lambda* (#:key inputs #:allow-other-keys)
            (symlink (string-append (assoc-ref inputs "kotlinx-coroutines-jdk8")
                                    "/share/java/kotlinx-coroutines-jdk8.jar")
                     "dependencies/kotlinx-coroutines-jdk8.jar")))))))

(load "intellij.scm")

(define java-proguard-gradle-5.3.1
  (package
    (inherit java-proguard-gradle-5-2-1)
    (version "5.3.1")
    (source
     (origin
       (inherit (package-source java-proguard-gradle-5-2-1))
       (uri (string-append "https://codeload.github.com/Guardsquare/proguard/tar.gz/"
                           "75e1375a466e7f891e6fd08df7ea45c9216c7892"))
       (file-name (string-append "proguard-" version ".tar.gz"))
       (sha256 (base32 "0fzmsx9q7a68z3ff9fk7jc82vg03wlqd4c0z3frigf86gkaqxyym"))))
    (arguments
     (let ((previous (package-version java-proguard-gradle-5-2-1)))
       (substitute-keyword-arguments (package-arguments java-proguard-gradle-5-2-1)
         ((#:phases phases)
          (let rewrite ((form phases))
            (cond ((equal? form previous) version)
                  ((pair? form) (map rewrite form))
                  (else form)))))))))

(define dokka-gradle-plugin-0.9.13
  (package
    (name "dokka-gradle-plugin")
    (version "0.9.13")
    (source
     (origin
       (method url-fetch)
       (uri (string-append "https://codeload.github.com/Kotlin/dokka/tar.gz/"
                           "f4f7642c90fef06f04cadc57835ed431ace69802"))
       (file-name (string-append "dokka-" version ".tar.gz"))
       (sha256 (base32 "09ny8mcj87myn6vc4p1ia5r4g0h4l57q8zl6g3rkf4w66ra25qn6"))))
    (build-system ant-build-system)
    (native-inputs (list kotlin-1.1.51 gradle-package))
    (arguments
     `(#:jdk ,icedtea-8
       #:jar-name "dokka-gradle-plugin.jar"
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((lib (string-append (assoc-ref inputs "kotlin") "/lib/"))
                    (stdlib (string-append lib "kotlin-stdlib.jar"))
                    (reflect (string-append lib "kotlin-reflect.jar"))
                    (runner "runners/gradle-plugin/src/main")
                    (classes "build/classes"))
               (mkdir-p classes)
               (apply invoke "java" "-cp"
                      (string-append lib "kotlin-compiler.jar:" stdlib ":" reflect)
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect" "-jvm-target" "1.6"
                      "-classpath"
                      (string-join
                       (cons stdlib (find-files (assoc-ref inputs "gradle") "\\.jar$"))
                       ":")
                      "-d" classes
                      (append (find-files "integration/src/main/kotlin" "\\.kt$")
                              (find-files (string-append runner "/kotlin") "\\.kt$")))
               (copy-recursively (string-append runner "/resources") classes)
               (substitute* (string-append classes
                             "/META-INF/gradle-plugins/org.jetbrains.dokka.properties")
                 (("<version>") ,version)))))
         (replace 'install
           (lambda* (#:key outputs #:allow-other-keys)
             (let* ((base (string-append (assoc-ref outputs "out")
                                         "/lib/m2/org/jetbrains/dokka/"
                                         "dokka-gradle-plugin/" ,version
                                         "/dokka-gradle-plugin-" ,version)))
               (mkdir-p (dirname base))
               (invoke "jar" "cf" (string-append base ".jar") "-C" "build/classes" ".")
               (call-with-output-file (string-append base ".pom")
                 (lambda (port)
                   (format port "<project xmlns=\"http://maven.apache.org/POM/4.0.0\">
  <modelVersion>4.0.0</modelVersion>
  <groupId>org.jetbrains.dokka</groupId>
  <artifactId>dokka-gradle-plugin</artifactId>
  <version>~a</version>
</project>~%" ,version)))))))))
    (home-page "https://github.com/Kotlin/dokka")
    (synopsis "Gradle runner for the Dokka documentation tool")
    (description "Builds the Dokka Gradle plugin and its integration interface.
The plugin resolves the documentation engine only when its task runs.")
    (license license:asl2.0)))

(define kotlinx-coroutines-jdk8-0.14.1
  (package
    (inherit kotlinx-coroutines-core-0.14.1)
    (name "kotlinx-coroutines-jdk8")
    (native-inputs (list kotlin-1.1.51 kotlinx-coroutines-core-0.14.1))
    (arguments
     `(#:jdk ,icedtea-8
       #:jar-name "kotlinx-coroutines-jdk8.jar"
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((lib (string-append (assoc-ref inputs "kotlin") "/lib/"))
                    (classpath (string-append lib "kotlin-stdlib.jar:"
                                               (assoc-ref inputs "kotlinx-coroutines-core")
                                               "/share/java/kotlinx-coroutines-core.jar")))
               (mkdir-p "build/classes")
               (apply invoke "java" "-cp"
                      (string-append lib "kotlin-compiler.jar:"
                                     lib "kotlin-reflect.jar:"
                                     lib "kotlin-stdlib.jar")
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect" "-jvm-target" "1.8"
                      "-Xcoroutines=enable" "-classpath" classpath
                      "-d" "build/classes"
                      (find-files "kotlinx-coroutines-jdk8/src/main/kotlin" "\\.kt$"))
               (mkdir-p "build/jar")
               (invoke "jar" "cf" "build/jar/kotlinx-coroutines-jdk8.jar"
                       "-C" "build/classes" "."))))
         (replace 'install (install-jars "build/jar")))))
    (synopsis "Java 8 futures integration for Kotlin coroutines")
    (description "Adds conversion between coroutines and Java 8 completion stages.")))

(define intellij-markdown-for-kotlin
  (package
    (name "intellij-markdown")
    (version "0.1-0.37e03ee")
    (source
     (origin
       (method url-fetch)
       ;; Kotlin's update_dependencies.xml selects the forKotlin tag.
       (uri (string-append "https://codeload.github.com/JetBrains/markdown/tar.gz/"
                           "37e03ee2bd123e5808d8f2a39dc2031407a32bb3"))
       (file-name (string-append name "-" version ".tar.gz"))
       (sha256 (base32 "1nkv0jfl414wkvqr4mrlnkhrv9r31i21xzk9pyv7qhsbqqahipw7"))))
    (build-system ant-build-system)
    (native-inputs (list kotlin-1.1.51))
    (arguments
     `(#:jdk ,icedtea-8
       #:source-dir "src"
       #:jar-name "markdown.jar"
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((lib (string-append (assoc-ref inputs "kotlin") "/lib/"))
                    (stdlib (string-append lib "kotlin-stdlib.jar")))
               (mkdir-p "build/classes")
               (apply invoke "java" "-cp"
                      (string-append lib "kotlin-compiler.jar:"
                                     lib "kotlin-reflect.jar:" stdlib)
                      "org.jetbrains.kotlin.cli.jvm.K2JVMCompiler"
                      "-no-stdlib" "-no-reflect" "-jvm-target" "1.6"
                      "-classpath" stdlib "-d" "build/classes"
                      (find-files "src" "\\.(kt|java)$"))
               (apply invoke "javac" "-source" "7" "-target" "7"
                      "-encoding" "UTF-8" "-classpath" (string-append "build/classes:" stdlib)
                      "-d" "build/classes" (find-files "src" "\\.java$"))
               (mkdir-p "build/jar")
               (invoke "jar" "cf" "build/jar/markdown.jar" "-C" "build/classes" "."))))
         (replace 'install (install-jars "build/jar")))))
    (home-page "https://github.com/JetBrains/markdown")
    (synopsis "Markdown parser used by Kotlin's IntelliJ plugin")
    (description "Builds the Kotlin and Java Markdown parser sources selected
by the Kotlin 1.1.60 IntelliJ integration.")
    (license license:asl2.0)))

(define* (kotlin-gradle-build-package version hash bootstrap-package
                                     #:key commit (patches '()))
  (define bootstrap-version (package-version bootstrap-package))
  (define base-package
    (release-package-by-inheriting-kotlin-package kotlin-1.1.51-source
    version hash patches
    #:bootstrap-package bootstrap-package
    #:set-native-inputs (lambda (inherited-inputs)
                          (modify-inputs inherited-inputs
                            (replace "gradle" gradle-package-with-kotlin-dsl)
                            (replace "kotlin-gradle-plugin-bootstrap"
                              bootstrap-package)
                            (append java-javaslang-2.0.6
                                    java-jsr305
                                    intellij-kotlin-sdk-172
                                    intellij-markdown-for-kotlin
                                    kotlinx-coroutines-core-0.14.1
                                    kotlinx-coroutines-jdk8-0.14.1
                                    java-proguard-gradle-5.3.1
                                    dokka-gradle-plugin-0.9.13
                                    gradle-kotlin-dsl-plugins-0.12.0
                                    gradle-shadow-plugin-2-0-1
                                    gradle-plugin-publish-reconstructed-0.9.7)))
    #:set-phases (lambda (inherited-phases)
                   `(modify-phases ,inherited-phases
                      (add-after 'prepare-1.1.51-dependencies 'prepare-1.1.60-dependencies
                        (lambda* (#:key inputs #:allow-other-keys)
                          (for-each
                           (lambda (entry)
                             (symlink (string-append (assoc-ref inputs (car entry))
                                                     "/share/java/" (cdr entry))
                                      (string-append "dependencies/" (cdr entry))))
                           '(("intellij-markdown" . "markdown.jar")
                             ("java-jsr305" . "jsr305.jar")
                             ("kotlinx-coroutines-jdk8" . "kotlinx-coroutines-jdk8.jar")))))
                      (add-before 'build 'configure-offline-gradle
                        (lambda* (#:key inputs #:allow-other-keys)
                          (let* ((repo (string-append (getcwd) "/bootstrap-maven"))
                                 (shadow-path "/com/github/jengelman/gradle/plugins/shadow/2.0.1"))
                            (copy-recursively
                             (canonicalize-path (getenv "KOTLIN_BOOTSTRAP_MAVEN_REPO"))
                             repo)
                            ,@(if commit
                                  '((copy-recursively
                                     (canonicalize-path
                                      (string-append (assoc-ref inputs "bootstrap-support")
                                                     "/lib/m2"))
                                     repo))
                                  '())
                            (for-each
                             (lambda (input)
                               (copy-recursively
                                (string-append (assoc-ref inputs input) "/lib/m2")
                                repo))
                             '("java-proguard-gradle" "dokka-gradle-plugin"))
                            (copy-recursively
                             (string-append (assoc-ref inputs "gradle-kotlin-dsl-plugins")
                                            "/lib/m2")
                             repo)
                            (copy-recursively
                             (string-append
                              (assoc-ref inputs "gradle-plugin-publish-reconstructed")
                              "/lib/m2")
                             repo)
                            (mkdir-p (dirname (string-append repo shadow-path)))
                            (symlink (string-append (assoc-ref inputs "gradle-shadow-plugin")
                                                    "/lib/m2" shadow-path)
                                     (string-append repo shadow-path))
                            (setenv "KOTLIN_BOOTSTRAP_MAVEN_REPO" repo)
                            (setenv "KOTLIN_BOOTSTRAP_COMPILER_HOME"
                                    (assoc-ref inputs "kotlin-gradle-plugin-bootstrap"))
                            (with-output-to-file "buildSrc/settings.gradle"
                              (lambda ()
                                (display "pluginManagement { repositories { maven { url = System.getenv('KOTLIN_BOOTSTRAP_MAVEN_REPO') } } }\n")))
                            (call-with-port (open-file "buildSrc/gradle.properties" "a")
                              (lambda (port)
                                (format port "~%buildSrc.kotlin.version=1.1.51~%buildSrc.kotlin.repo=~a~%" repo)))
                            (call-with-port (open-file "gradle.properties" "a")
                              (lambda (port)
                                (format port ,(string-append "~%build.number=" version
                                                             "~%bootstrap.kotlin.version=" bootstrap-version
                                                             "~%bootstrap.kotlin.repo=~a~%")
                                        repo)))
                            ;; Apply the version substitution from TeamCityBuild.xml.
                            (substitute* "core/util.runtime/src/org/jetbrains/kotlin/config/KotlinCompilerVersion.java"
                              (("VERSION = \"@snapshot@\"")
                               ,(string-append "VERSION = \"" version "\"")))
                            (substitute* "gradle.properties"
                              (("^(org\\.gradle\\.jvmargs=.*)\n" _ args)
                               (string-append args
                                              " --add-modules=java.xml.bind -Dfile.encoding=UTF-8\n")))
                            (mkdir-p "build")
                            (call-with-output-file "build/gradle-init.gradle"
                              (lambda (port)
                                (display "gradle.beforeProject { project ->\n" port)
                                (display "    project.buildscript.repositories.maven {\n" port)
                                (format port "        url = System.getenv('KOTLIN_BOOTSTRAP_MAVEN_REPO')~%")
                                (display "    }\n}\n" port)))
                            (substitute* "settings.gradle"
                              (("System\\.getProperty\\(\"bootstrap.kotlin.repo\"\\)")
                               "System.getenv(\"KOTLIN_BOOTSTRAP_MAVEN_REPO\")")
                              (("pluginManagement \\{\n")
                               "pluginManagement {\n\
    resolutionStrategy {\n\
        eachPlugin {\n\
            if (requested.id.id == 'com.craigburke.karma') {\n\
                useModule(\"com.craigburke.gradle:karma:\" + requested.version)\n\
            } else if (requested.id.id == 'com.moowork.node') {\n\
                useModule(\"com.moowork.gradle:gradle-node-plugin:\" + requested.version)\n\
            }\n\
        }\n\
    }\n"))
                            (substitute* "build.gradle.kts"
                              (("    tasks\\.withType<org\\.jetbrains\\.kotlin\\.gradle\\.dsl\\.KotlinCompile<\\*>> \\{\n")
                               "    tasks.withType<org.jetbrains.kotlin.gradle.tasks.AbstractKotlinCompileTool<*>> {\n\
        compilerJarFile = rootProject.file(\"dist/kotlin-compiler-for-maven.jar\")\n\
    }\n\
\n\
    tasks.withType<org.jetbrains.kotlin.gradle.dsl.KotlinCompile<*>> {\n"))
                            (substitute* "build.gradle.kts"
                              (("        options\\.forkOptions\\.javaHome = file\\(javaHome\\)\n" line)
                               (string-append
                                line
                                "        sourceCompatibility = if (javaHome == defaultJavaHome) defaultJvmTarget else javaVersion\n"
                                "        targetCompatibility = sourceCompatibility\n"
                                "        options.encoding = \"UTF-8\"\n"))
                              (("    tasks\\.withType<Jar> \\{\n" line)
                               (string-append
                                line
                                "        isPreserveFileTimestamps = false\n"
                                "        isReproducibleFileOrder = true\n")))
                            (substitute* "libraries/commonConfiguration.gradle"
                              (("organization = 'JetBrains'")
                               "organization 'JetBrains'")
                              (("                mavenDeployer \\{\n" line)
                               (string-append line
                                "                    addProtocolProviderJars([file(System.getenv('KOTLIN_MAVEN_WAGON_CONNECTOR_JAR'))])\n")))
                            (substitute* "buildSrc/src/main/kotlin/plugins/PublishedKotlinModule.kt"
                              (("setProperty\\(\"organization\", \"JetBrains\"\\)")
                               "\"organization\"(\"JetBrains\")")
                              (("                        mavenDeployer \\{\n" line)
                               (string-append line
                                "                            addProtocolProviderJars(listOf(file(System.getenv(\"KOTLIN_MAVEN_WAGON_CONNECTOR_JAR\"))))\n")))
                            (substitute* "libraries/tools/kotlin-stdlib-js-merger/build.gradle"
                              (("compile \"org.jetbrains.kotlin:kotlin-compiler:\\$bootstrapKotlinVersion\"")
                               "compile files(['kotlin-compiler', 'kotlin-stdlib', 'kotlin-reflect', 'kotlin-script-runtime'].collect {
        System.getenv('KOTLIN_BOOTSTRAP_COMPILER_HOME') + '/lib/' + it + '.jar'
    })"))
                            (substitute* "buildSrc/src/main/kotlin/dependencies.kt"
                              (("System\\.getProperty\\(\"java.home\"\\)")
                               "File(System.getenv(\"JDK_18\"), \"jre\").path"))
                            (substitute* '("compiler/cli/build.gradle.kts"
                                           "eval4j/build.gradle.kts"
                                           "ultimate/build.gradle.kts")
                              (("files\\(\"\\$\\{System\\.getProperty\\(\"java\\.home\"\\)\\}/\\.\\./lib/tools\\.jar\"\\)")
                               "files(toolsJar())"))
                            ;; Reuse the classpath inputs already staged for
                            ;; Ant instead of resolving overlapping Maven jars.
                            (substitute* '("ant/build.gradle.kts"
                                           "compiler/cli/build.gradle.kts"
                                           "compiler/conditional-preprocessor/build.gradle.kts"
                                           "compiler/daemon/build.gradle.kts"
                                           "compiler/frontend/build.gradle.kts"
                                           "js/js.tests/build.gradle.kts"
                                           "prepare/compiler/build.gradle.kts"
                                           "prepare/idea-plugin/build.gradle.kts")
                              (("commonDep\\(\"org.apache.ant\", *\"ant\"\\)")
                               "preloadedDeps(\"ant\", subdir = \"ant-1.8/lib\")")
                              (("commonDep\\(\"io.javaslang\", *\"javaslang\"\\)")
                               "preloadedDeps(\"javaslang-2.0.6.jar\")")
                              (("commonDep\\(\"org.jline\", *\"jline\"\\)")
                               "preloadedDeps(\"jline-reader\", \"jline-terminal\", subdir = \"jline3\")")
                              (("commonDep\\(\"org.fusesource.jansi\", *\"jansi\"\\)")
                               "preloadedDeps(\"jansi\", \"jansi-native\", \"hawtjni-runtime\")")
                              (("commonDep\\(\"com.google.code.findbugs\", *\"jsr305\"\\)")
                               "preloadedDeps(\"jsr305\")"))
                            (substitute* "build.xml"
                              ;; Ant's dist target already cleaned the tree.
                              ;; Gradle's clean would delete the compiler Ant
                              ;; just built and which Gradle needs below.
                              (("<run-gradle-build tasks=\"clean dist publish\"")
                               ;; The standalone Maven scripting integration
                               ;; has its own dependencies and publication.
                               "<run-gradle-build tasks=\"dist publish -x :kotlin-script-util:publish\"")
                              (("<pathelement path=\"compiler/cli/cli-common/\"/>")
                               "<pathelement path=\"compiler/cli/cli-common/src\"/>")
                              ;; The package builds the toolchain with
                              ;; bootstrap.build.no.tests enabled.
                              ((",kotlin-build-common-test\" />")
                               "\" />")
                              (("<fileset dir=\"\\$\\{idea\\.sdk\\}\" includes=\"core/\\*\\.jar\"/>")
                               "<fileset dir=\"${idea.sdk}\" includes=\"core/*.jar\"
            excludes=\"core/annotations.jar,core/asm-all.jar,core/log4j.jar,core/snappy-in-java-0.5.1.jar,core/trove4j.jar,core/util.jar,core/xpp3-1.1.4-min.jar\"/>")
                              (("--no-daemon -Dkotlin.compiler.execution.strategy=out-of-process")
                               "--offline --configure-on-demand --init-script build/gradle-init.gradle --no-daemon -Dmaven.repo.local=${basedir}/build/maven-local -Dkotlin.compiler.execution.strategy=in-process")))))
                      (add-after 'configure-offline-gradle 'prepare-intellij-sdk
                        (lambda* (#:key inputs #:allow-other-keys)
                          (let ((sdk (assoc-ref inputs "intellij-kotlin-sdk")))
                            ;; Gradle resolves the upstream artifact names.
                            ;; Ant continues to use its explicitly named jars.
                            (for-each
                             (lambda (jar)
                               (symlink (string-append sdk "/lib/" jar)
                                        (string-append "ideaSDK/core/" jar)))
                             '("annotations.jar" "asm-all.jar" "log4j.jar"
                               "snappy-in-java-0.5.1.jar" "util.jar"
                               "xpp3-1.1.4-min.jar"))
                            (symlink "jetbrains-trove4j.jar"
                                     "ideaSDK/core/trove4j.jar")
                            (for-each
                             (lambda (directory)
                               (let ((source (string-append sdk "/" directory))
                                     (destination (string-append "ideaSDK/" directory)))
                                 (mkdir-p destination)
                                 (for-each
                                  (lambda (jar)
                                    (let ((target (string-append destination "/"
                                                                 (substring jar (+ 1 (string-length source))))))
                                      (mkdir-p (dirname target))
                                      ;; Keep the source-built compiler inputs
                                      ;; prepared by the inherited phases.
                                      (unless (file-exists? target)
                                        (symlink jar target))))
                                  (find-files source "\\.jar$"))))
                             '("lib" "plugins" "jps")))))
                      (replace 'install-compiler-embeddable
                        (lambda* (#:key outputs #:allow-other-keys)
                          (let* ((lib (string-append (assoc-ref outputs "out") "/lib"))
                                 (repo (string-append lib "/m2"))
                                 (version ,version))
                            (copy-recursively "build/repo" repo)
                            ;; Fixed-version consumers resolve the original POMs
                            ;; and artifacts without mutable Maven metadata.
                            (for-each delete-file
                                      (find-files repo "^maven-metadata\\.xml(\\..*)?$"))
                            (copy-file
                             (string-append repo "/org/jetbrains/kotlin/"
                                            "kotlin-compiler-embeddable/" version
                                            "/kotlin-compiler-embeddable-" version ".jar")
                             (string-append lib "/kotlin-compiler-embeddable.jar"))
                            (copy-file
                             (string-append lib "/sam-with-receiver-compiler-plugin.jar")
                             (string-append lib "/kotlin-sam-with-receiver-compiler-plugin.jar")))))))))
  (if commit
      (package
        (inherit base-package)
        (source
         (origin
           (inherit (package-source base-package))
           (method git-fetch)
           (uri (git-reference
                 (url "https://github.com/JetBrains/kotlin.git")
                 (commit commit)))
           (file-name (git-file-name "kotlin" version))))
        (native-inputs
         (cons `("bootstrap-support" ,kotlin-1.1.51)
               (package-native-inputs base-package))))
      base-package))

(define-public kotlin-1.1.60
  (kotlin-gradle-build-package
   "1.1.60" "0il3b3bh24cvj06ajarlxi67x622zlhs3aw3d0x5sjiixasj6lh1"
   kotlin-1.1.60-compiler
   #:patches '("patches/kotlin-1.1.60-offline-build-scan.patch"
               "patches/kotlin-1.1.60-skip-android.patch"
               "patches/kotlin-1.1.60-gradle-no-android.patch")))

(define-public kotlin-1.2.0-dev-20
  (kotlin-gradle-build-package
   "1.2.0-dev-20" "0pvc74w5d3gqv5fblf3fgaycx8xbvhpmyfg71qsj6mk4zbynrvgh"
   kotlin-1.1.60
   #:commit "5c2962e19552e0ed3121ca6ec9e5f8eabe8b17c7"
   #:patches '("patches/kotlin-1.2-bootstrap-relocation.patch"
               "patches/kotlin-1.2-bootstrap-js-jre9.patch")))

(define-public kotlin-1.2.0-dev-33
  (kotlin-gradle-build-package
   "1.2.0-dev-33" "0qiv233rglx9q70dzfhqpbwd6i8h282hd0p6hkpf4v8xi9zk7rkd"
   kotlin-1.2.0-dev-20
   #:commit "71e97e32e0bb285851780a844efc60f2751bcea7"
   #:patches '("patches/kotlin-1.2-bootstrap-relocation.patch"
               "patches/kotlin-1.2-bootstrap-js-jre9.patch")))

(define-public kotlin-1.2.0-dev-102
  (kotlin-gradle-build-package
   "1.2.0-dev-102" "11qgjhb9cpdj874afb6dlwl9zdfa1ld2hbapasywbmhzalhr20a1"
   kotlin-1.2.0-dev-33
   #:commit "748dbc382ca5efb8e4b876cbb6d7df7d90c1399d"
   #:patches '("patches/kotlin-1.2-bootstrap-relocation.patch")))

(define-public kotlin-1.2.0
  (kotlin-gradle-build-package
   "1.2.0" "0dys67lp9hb2qqs48s4dcmhh1gkpdh6kkza17b4qnd8pindww481"
   kotlin-1.2.0-dev-102
   #:commit "9bfc3402fe8817edbee83dddda5c0a7a8cef43d1"))

kotlin-1.2.0
