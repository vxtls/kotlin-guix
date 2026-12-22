;;;    Copyright 2025-2026 TarCV
;;;
;;; This file is part of an unofficial package collection for GNU Guix.
;;;
;;; This package collection is free software; you can redistribute it and/or modify it
;;; under the terms of the GNU General Public License as published by
;;; the Free Software Foundation; either version 3 of the License, or (at
;;; your option) any later version.
;;;
;;; This package collection is distributed in the hope that it will be useful, but
;;; WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;;; GNU General Public License for more details.
;;;
;;; You should have received a copy of the GNU General Public License
;;; along with this package collection.  If not, see <http://www.gnu.org/licenses/>.

(define-module (gradle)
  #:use-module (guix)
  #:use-module ((guix licenses)
                 #:prefix license:)
  #:use-module (gnu packages)
  #:use-module (gnu packages base)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages cran)
  #:use-module (gnu packages diffoscope)
  #:use-module (gnu packages docbook)
  #:use-module (gnu packages groovy)
  #:use-module (gnu packages java)
  #:use-module (gnu packages java-compression)
  #:use-module (gnu packages java-xml)
  #:use-module (gnu packages javascript)
  #:use-module (gnu packages libffi)
  #:use-module (gnu packages maven)
  #:use-module (gnu packages maven-parent-pom)
  #:use-module (gnu packages ncurses)
  #:use-module (gnu packages pkg-config)
  #:use-module (gnu packages web)
  #:use-module (guix build utils)
  #:use-module (guix build-system ant)
  #:use-module (guix build-system gnu)
  #:use-module (guix build-system maven)
  #:use-module (guix git-download)
  #:use-module (guix svn-download)
  #:use-module ((guix utils) #:select (%current-system target-x86?)))

(define (openjdk10-build-phases)
  (if (target-x86? (%current-system))
      '(modify-phases %standard-phases
         (add-after 'set-paths 'limit-openjdk10-avx
           (lambda _
             ;; OpenJDK 10 can corrupt data on its AVX-512 path.
             (setenv "JAVA_TOOL_OPTIONS" "-XX:UseAVX=2"))))
      '%standard-phases))

; TODO: ensure all packages here reproducible
; TODO: review all comments for if they should start with ; or ;; or ;;;
; TODO: fix all groovy modules with this issue:
(define groovy-nio
  (module-ref (resolve-module '(gnu packages groovy)) 'groovy-nio))
(define groovy-nio-fixed
  (package
    (inherit groovy-nio)
    (arguments
      (substitute-keyword-arguments (package-arguments groovy-nio)
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
              (add-before 'build 'generate-metadata
                (lambda _
                  (let ((dir "build/classes/META-INF/groovy"))
                    (mkdir-p dir)
                    (call-with-output-file (string-append dir "/org.codehaus.groovy.runtime.ExtensionModule")
                      (lambda (port)
                        (format port "moduleName=~a~%" ,(package-name groovy-nio))
                        (format port "moduleVersion=~a~%" ,(package-version groovy-nio))
                        (format port "extensionClasses=org.apache.groovy.nio.extensions.NioExtensions~%")
                        (format port "staticExtensionClasses=~%"))))))))))))
(define groovy-xml
  (module-ref (resolve-module '(gnu packages groovy)) 'groovy-xml))
(define groovy-xml-fixed
  (package
    (inherit groovy-xml)
    (arguments
      (substitute-keyword-arguments (package-arguments groovy-xml)
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
              (add-before 'build 'generate-metadata
                (lambda _
                  (let ((dir "build/classes/META-INF/groovy"))
                    (mkdir-p dir)
                    (call-with-output-file (string-append dir "/org.codehaus.groovy.runtime.ExtensionModule")
                      (lambda (port)
                        (format port "moduleName=~a~%" ,(package-name groovy-xml))
                        (format port "moduleVersion=~a~%" ,(package-version groovy-xml))
                        (format port "extensionClasses=org.apache.groovy.xml.extensions.XmlExtensions~%")
                        (format port "staticExtensionClasses=~%"))))))))))))
(define groovy-fixed
  ((package-input-rewriting `((,groovy-nio . ,groovy-nio-fixed) (,groovy-xml . ,groovy-xml-fixed)))
    groovy))

(define groovy-test  ; TODO: make the package public instead
  (module-ref (resolve-module '(gnu packages groovy)) 'groovy-test))

(define java-jcommander-new
  (package
    (inherit java-jcommander)
    (version "1.85")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                     (url "https://github.com/cbeust/jcommander")
                     (commit version)))
              (file-name (git-file-name "java-jcommander" version))
              (sha256 (base32 "1mlhk77vbhsdbf1k6h0k22aamckw2ncxjzf0pk6sj5sr4587glna"))))))

(define java-plexus-containers-parent-pom-1.7 ; TODO: add this dependency to java-plexus-container-default-1.7 instead?
  (module-ref (resolve-module '(gnu packages java)) 'java-plexus-containers-parent-pom-1.7))
(define make-apache-parent-pom
  (module-ref (resolve-module '(gnu packages maven-parent-pom)) 'make-apache-parent-pom))
(define make-apache-commons-parent-pom ; TODO: add this dependency to the relevant package?
  (module-ref (resolve-module '(gnu packages maven-parent-pom)) 'make-apache-commons-parent-pom))

(define maven-3.0-model-builder-fixed
  (package/inherit
    maven-3.0-model-builder
    (source (origin
              (inherit (package-source maven-3.0-model-builder))
              (patches (cons "vendor/gradle-guix/patches/maven-3.0-model-builder-interpolator-fix.patch"
                         (origin-patches (package-source maven-3.0-model-builder))))))))
(define (fix-maven-3.0 pkg)
  ((package-input-rewriting `((,maven-3.0-model-builder . ,maven-3.0-model-builder-fixed)))
    pkg))

(define-public ant-junitlauncher
  (package
    (inherit ant/java8)
    (name "ant-junitlauncher")
    (arguments
      (substitute-keyword-arguments (package-arguments ant/java8)
        ((#:phases phases '%standard-phases)
          #~(modify-phases #$phases
              (add-after 'unpack 'link-junit-platform
                (lambda* (#:key inputs #:allow-other-keys)
                  (for-each (lambda (pkg)
                              (for-each (lambda (file)
                                          (symlink file
                                            (string-append "lib/optional/"
                                              (basename file))))
                                (find-files (assoc-ref inputs pkg) "\\.jar$")))
                    (list "java-junit-platform-commons"
                          "java-junit-platform-engine"
                          "java-junit-platform-launcher"))))
              (add-after 'build 'install
                (lambda _
                  (let ((share (string-append #$output "/share/java"))
                         (bin   (string-append #$output "/bin"))
                         (lib   (string-append #$output "/lib")))
                    (mkdir-p share)
                    (install-file (string-append lib "/ant-junitlauncher.jar") share)
                    (delete-file-recursively bin)
                    (delete-file-recursively lib))))))))
    (propagated-inputs
      (modify-inputs (package-propagated-inputs ant/java8)
        (prepend java-junit-platform-launcher-5)))))

(define-public apache-commons-parent-pom-42
  (make-apache-commons-parent-pom
    "42" "1x7hpi2zwibfd73ixwabg86qywn9s999a6rbsay28lwg2yp9ldng"
    apache-parent-pom-18))

(define-public java-sonatype-aether-impl-1.13
  (package
    (inherit java-sonatype-aether-api-1.13)
    (name "java-sonatype-aether-impl")
    (source
      (origin
        (inherit (package-source java-sonatype-aether-api-1.13))
        (patches (append
                   (origin-patches (package-source java-sonatype-aether-api-1.13))
                   '("vendor/gradle-guix/patches/java-sonatype-aether-impl-1.13-test-fix.patch")))))
    (arguments
      `(#:jar-name "aether-impl.jar"
         #:source-dir "aether-impl/src/main/java"
         #:test-dir "aether-impl/src/test"
         #:phases
         (modify-phases %standard-phases
           (add-before 'install 'fix-pom
             (lambda _
               (substitute* "aether-impl/pom.xml"
                 (("org.sonatype.sisu") "org.codehaus.plexus")
                 (("sisu-inject-plexus") "plexus-container-default"))
               #t))
           (add-after 'build 'generate-metadata
             (lambda _
               (invoke "java" "-cp" (string-append (getenv "CLASSPATH") ":build/classes")
                 "org.codehaus.plexus.metadata.PlexusMetadataGeneratorCli"
                 "--source" "src/main/java"
                 "--output" "build/classes/META-INF/plexus/components.xml"
                 "--classes" "build/classes"
                 "--descriptors" "build/classes/META-INF")
               #t))
           (add-after 'generate-metadata 'rebuild
             (lambda _
               (invoke "ant" "jar")
               #t))
           (replace 'install (install-from-pom "aether-impl/pom.xml")))))
    (propagated-inputs
      `(("java-sonatype-aether-api" ,java-sonatype-aether-api-1.13)
        ("java-sonatype-aether-spi" ,java-sonatype-aether-spi-1.13)
        ("java-sonatype-aether-util" ,java-sonatype-aether-util-1.13)
        ("java-plexus-component-annotations" ,java-plexus-component-annotations)
        ("java-plexus-container-default" ,java-plexus-container-default-1.7)
        ("java-slf4j-api" ,java-slf4j-api)))
    (native-inputs
      (list java-junit java-plexus-component-metadata
            java-sonatype-aether-test-util-1.13))))

(define-public groovy-spock-core
  (package
    (name "groovy-spock-core")
    (version "2.3")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/spockframework/spock/archive/refs/tags/spock-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0jv36c54r5c7yqbjp7pmh2773h97gcvfa6b3wyf3js74ra99f1rp"))
        (modules '((guix build utils)))
        (patches '("vendor/gradle-guix/patches/groovy-spock-core-2.3-condition-attributes.patch"
                   "vendor/gradle-guix/patches/groovy-spock-core-2.3-groovy-before-3.0.6.patch"
                   "vendor/gradle-guix/patches/groovy-spock-core-2.3-no-h2.patch"))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list ant-junitlauncher groovy-ant-fixed groovy-test java-jetbrains-annotations java-asm-8
                         java-byte-buddy-dep java-cglib java-junit-platform-testkit-5 java-objenesis))
    (propagated-inputs (list groovy-fixed java-hamcrest-library java-junit-platform-engine-5))
    (arguments
      `(#:ant ,ant/java8 ; required for ant-junitlauncher 
         #:jar-name "spock-core.jar"
         #:jdk ,openjdk10
         #:source-dir "spock-core/src/main"
         #:test-dir "spock-specs/src/test"
         #:phases (modify-phases ,(openjdk10-build-phases)
                    (add-before 'build 'patch-build.xml
                      (lambda _
                        (substitute* "build.xml"
                          (("<javac ([^>]+)>(([^/]+(/[^j])?)*)</javac>" all args body) (string-append
                                                          "<taskdef name=\"groovyc\" classname=\"org.codehaus.groovy.ant.Groovyc\" classpathref=\"classpath\"/>"
                                                          "<groovyc " args " fork=\"true\">"
                                                          body
                                                          ; release=8 is needed because of '_' field in Specification.java
                                                          ; (such names are disallowed in newer language versions):
                                                          "<javac debug=\"true\" " args " release=\"8\">"
                                                          body
                                                          "</javac></groovyc>")))))
                    (add-after 'build 'build-resources
                      (lambda _
                        (substitute* (find-files "spock-core/src/main/resources" ".*")
                          (("@version@") (string-append ,version "-groovy-3.0")) ; TODO: compute from groovy version
                          (("@minGroovyVersion@") "3.0.0")
                          (("@maxGroovyVersion@") "3.9.99"))
                        (copy-recursively "spock-core/src/main/resources" "build/classes")
                        (invoke "ant" "-Dant.executor.class=org.apache.tools.ant.helper.IgnoreDependenciesExecutor" "jar"))) ; TODO: use this trick in other Guix packages
                    (add-before 'check 'configure-check
                      (lambda _
                        (substitute* "build.xml"
                          (("<junit[ >].*</junit>|<junit[[:space:]]*/>")
                            "<junitlauncher printsummary=\"true\" haltonfailure=\"yes\">
  <classpath>
    <pathelement path=\"${env.CLASSPATH}\"/>
    <pathelement location=\"${test.home}/resources\"/>
    <pathelement location=\"${classes.dir}\"/>
    <pathelement location=\"${test.classes.dir}\"/>
  </classpath>
  <listener type=\"legacy-brief\" sendSysOut=\"true\" sendSysErr=\"true\"/>
  <testclasses outputdir=\"${test.home}/test-reports\">
    <fork>
      <jvmarg value=\"-Dorg.spockframework.mock.testType=all\"/><!-- any value except 'plain' is good here -->
    </fork>
    <fileset dir=\"${test.classes.dir}\"/>
  </testclasses></junitlauncher>"))

                        (delete-file ; depends on h2database
                          "spock-specs/src/test/groovy/org/spockframework/smoke/parameterization/SqlDataSource.groovy")
                        (copy-recursively "spock-specs/src/test-groovy-ge-3.0" "spock-specs/src/test") ; for Groovy >= 3.0
                        (copy-recursively "spock-specs/mock-integration/src/test" "spock-specs/src/test")))
                    (add-before 'install 'generate-pom.xml
                      (generate-pom.xml "pom.xml"
                        "org.spockframework"
                        "spock-core"
                        (string-append ,version "-groovy-3.0") ; TODO: compute from groovy version
                        #:dependencies '(("org.codehaus.groovy" "groovy"
                                           ,(package-version (this-package-input "groovy")))
                                         ("org.hamcrest" "hamcrest-library"
                                           ,(package-version (this-package-input "java-hamcrest-library")))
                                         ("org.junit.platform" "junit-platform-engine"
                                           ,(package-version (this-package-input "java-junit-platform-engine"))))))
                    (replace 'install
                      (install-from-pom "pom.xml")))))
    (home-page "https://spockframework.org/")
    (synopsis "BDD-style developer testing and specification framework for Java and Groovy applications.
     This is the core framework module - the only mandatory module.")
    (description "Spock is a testing and specification framework for Java and Groovy applications.
     What makes it stand out from the crowd is its beautiful and highly expressive specification language.
      Thanks to its JUnit runner, Spock is compatible with most IDEs, build tools, and continuous integration servers.")
    (license license:asl2.0)))

(define-public groovy-spock-junit4
  (package
    (inherit groovy-spock-core)
    (name "groovy-spock-junit4")
    (native-inputs (list ant-junitlauncher groovy-ant-fixed groovy-test java-jetbrains-annotations
                         java-junit-platform-testkit-5))
    (propagated-inputs (list java-junit groovy-spock-core))
    (arguments
      `(#:ant ,ant/java8 ; required for ant-junitlauncher
        #:jar-name "spock-junit4.jar"
        #:jdk ,openjdk9
        #:source-dir "spock-junit4/src/main"
        #:test-dir "spock-junit4/src/test"
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'patch-build.xml
                      (lambda _
                        (substitute* "build.xml"
                          (("<javac ([^>]+)>(([^/]+(/[^j])?)*)</javac>" all args body) (string-append
                                                          "<taskdef name=\"groovyc\" classname=\"org.codehaus.groovy.ant.Groovyc\" classpathref=\"classpath\"/>"
                                                          "<groovyc " args " fork=\"true\">"
                                                          body
                                                          "<javac debug=\"true\" " args ">"
                                                          body
                                                          "</javac></groovyc>")))))
                   (add-before 'build 'copy-resources
                     (lambda _
                       (copy-recursively "spock-junit4/src/main/resources" "build/classes")))
                   (add-before 'check 'configure-check
                     (lambda _
                       (substitute* "build.xml"
                         (("<junit[ >].*</junit>|<junit[[:space:]]*/>")
                           "<junitlauncher printsummary=\"true\" haltonfailure=\"yes\">
 <classpath>
   <pathelement path=\"${env.CLASSPATH}\"/>
   <pathelement location=\"${test.home}/resources\"/>
   <pathelement location=\"${classes.dir}\"/>
   <pathelement location=\"${test.classes.dir}\"/>
 </classpath>
 <listener type=\"legacy-brief\" sendSysOut=\"true\" sendSysErr=\"true\"/>
 <testclasses outputdir=\"${test.home}/test-reports\">
   <fork/>
   <fileset dir=\"${test.classes.dir}\"/>
 </testclasses></junitlauncher>"))

                       (copy-recursively "spock-junit4/src/test-groovy-le-3.0" "spock-junit4/src/test") ; for Groovy <= 3.0
                     ))
                   (add-before 'install 'generate-pom.xml
                     (generate-pom.xml "pom.xml"
                       "org.spockframework"
                       "spock-junit4"
                       (string-append ,(package-version groovy-spock-core) "-groovy-3.0"))) ; TODO: compute from groovy version
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (synopsis "BDD-style developer testing and specification framework for Java and Groovy applications.
     This package provides the module for JUnit 4.")))

(define-public java-apiguardian
  (package
    (name "java-apiguardian")
    (version "1.1.2")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/apiguardian-team/apiguardian/archive/refs/tags/r" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1v3hx78gbhvri2n5v7cgc1spszz10ghd6iapx258c0gkn9l5hrar"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "apiguardian.jar"
        #:source-dir "src/main/java"
        #:tests? #f ; no tests in the project
        #:phases (modify-phases %standard-phases
                   (add-before 'install 'generate-pom.xml
                     (generate-pom.xml "pom.xml"
                       "org.apiguardian" "apiguardian-api" ,version))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://apiguardian-team.github.io/apiguardian/docs/current/api/")
    (synopsis "Java annotation for documenting the @API status of types and members in Java APIs. Maintained by the JUnit team.")
    (description "Library that provides the @API annotation that is used to annotate public types, methods, constructors,
     and fields within a framework or application in order to publish their status and level of stability and to indicate
      how they are intended to be used by consumers of the API.")
    (license license:asl2.0)))

(define java-assertj-new ; TODO: update the inherited package
  (package
    (inherit java-assertj)
    (version "3.27.6")
    (source (origin
              (method git-fetch)
              (uri (git-reference
                     (url "https://github.com/assertj/assertj")
                     (commit (string-append "assertj-build-" version))))
              (file-name (git-file-name (package-name java-assertj) version))
              (sha256 (base32 "13zs88wblk71kqz1g6j71mybabqibcms7p1pl5fkjyb4w7baz6la"))))
    (propagated-inputs (list java-byte-buddy-dep java-junit-jupiter-java-api-5))
    (arguments
      `(,@(substitute-keyword-arguments (package-arguments java-assertj)
        ((#:source-dir _ #f) "assertj-core/src/main/java"))))))

; Avoid pack200 as it depends on old version of ASM library
(define java-commons-compress-no-pack200 ; TODO: patch dependent package instead
  (package
    (inherit java-commons-compress)
    (propagated-inputs
      (list java-brotli
            java-osgi-core
            java-xz
            java-zstd
            apache-commons-parent-pom-52))
    (arguments
      (substitute-keyword-arguments (package-arguments java-commons-compress)
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (add-before 'build 'remove-pack200
               (lambda _
                 (delete-file-recursively "src/main/java/org/apache/commons/compress/compressors/pack200")
                 (delete-file-recursively "src/main/java/org/apache/commons/compress/harmony")
                 (delete-file "src/main/java/org/apache/commons/compress/compressors/CompressorStreamFactory.java")
                 (delete-file "src/main/java/org/apache/commons/compress/java/util/jar/Pack200.java")))))))))

(define-public java-eddsa
  (package
    (name "java-eddsa")
    (version "0.3.0")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/str4d/ed25519-java/archive/refs/tags/v" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "045340m6xsqxnnbff4gixd66h91dvcqwfag0dk80pnximwqj76m8"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (native-inputs (list java-junit java-hamcrest-all))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "eddsa.jar"
        #:test-dir "test"
        #:phases (modify-phases %standard-phases
                   (add-before 'check 'prepare-test-sources
                     (lambda _
                       (mkdir-p "test/java")
                       (rename-file "test/net" "test/java/net")))
                   (add-before 'check 'prepare-test-data
                     (lambda _
                       (let* ((basedir "test")
                              (prefix-length (string-length basedir)))
                         (for-each
                         (lambda (file)
                           (let ((relative-path (string-drop file (+ prefix-length 1))))
                             (mkdir-p (string-append "test/resources/" (dirname relative-path)))
                             (rename-file file (string-append "test/resources/" relative-path))))
                         (find-files basedir "[^.]+")))))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/str4d/ed25519-java")
    (synopsis "Pure Java implementation of EdDSA")
    (description "This is an implementation of EdDSA in Java. Structurally, it is based on the ref10 implementation in
SUPERCOP (see https://ed25519.cr.yp.to/software.html).

There are two internal implementations:

A port of the radix-2^51 operations in ref10 - fast and constant-time, but only useful for Ed25519.
A generic version using BigIntegers for calculation - a bit slower and not constant-time, but compatible with any EdDSA
parameter specification.")
    (license license:cc0)))

(define java-equalsverifier-3
  (package
    (name "java-equalsverifier")
    (version "3.19.4")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/jqno/equalsverifier/archive/refs/tags/equalsverifier-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0ha74qdnkadybhb5l3ffa2pvr4n0z1ym47ybjbi41i2ffap8n491"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (native-inputs (list java-guava java-joda-time))
    (propagated-inputs (list java-byte-buddy-dep java-objenesis))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "equalsverifier.jar"
        #:source-dir "equalsverifier-core/src/main"
        #:tests? #f
        #:phases (modify-phases %standard-phases
                   (add-before 'install 'generate-pom.xml ; because some dependencies are not mavenized in Guix
                     (generate-pom.xml "pom.xml"
                       "nl.jqno.equalsverifier" "equalsverifier" ,version
                       #:dependencies '(("net.bytebuddy" "byte-buddy-dep"
                                          ,(package-version (this-package-input "java-byte-buddy-dep")))
                                        ("org.objenesis" "objenesis"
                                          ,(package-version (this-package-input "java-objenesis"))))))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://jqno.nl/equalsverifier")
    (synopsis "Makes testing equals() and hashCode() in Java a one-liner")
    (description "EqualsVerifier can be used in Java unit tests to verify whether the contract for the equals and
     hashCode methods is met.")
    (license license:asl2.0)))

(define java-jte-runtime/no-tests
  (package
    (name "java-jte-runtime")
    (version "3.2.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/casid/jte/archive/refs/tags/" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1sp31cmj9vn4d933vvdqg6ibv1ixvndrhawyr4m4amkh9nh3cdsf"))
        (modules '((guix build utils)))
        (patches '("vendor/gradle-guix/patches/java-jte-skip-tests.patch"))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "java-jte-runtime.jar"
        #:jdk ,openjdk17
        #:source-dir "jte-runtime/src/main/java"
        #:tests? #f ; tests are implemented in java-jte-runtime package to break dependency loops
        #:test-dir "jte-runtime/src/test"
        #:phases (modify-phases %standard-phases
                   (replace 'install
                     (install-from-pom "jte-runtime/pom.xml")))))
    (home-page "https://jte.gg")
    (synopsis "Secure and speedy templates for Java and Kotlin. This package provides the runtime")
    (description "Designed to introduce as few new keywords as possible and builds upon existing language features,
     making it straightforward to reason about what a template does.")
    (license license:asl2.0)))

(define-public java-jte-runtime
  (let ((base-package java-jte-runtime/no-tests))
    (package
      (inherit base-package)
      (native-inputs (modify-inputs (package-native-inputs base-package)
                       (append ant-junitlauncher java-assertj-new base-package)))
      (arguments
        `(#:ant ,ant/java8
           ,@(substitute-keyword-arguments (package-arguments base-package)
               ((#:tests? _ #f) #t)
               ((#:phases _ %standard-phases) `(modify-phases %standard-phases
                                (delete 'build)
                                (add-before 'check 'configure-check ; TODO: extract this phase for use in other packages
                                  (lambda _
                                    (substitute* "build.xml"
                                      (("<junit[ >].*</junit>|<junit[[:space:]]*/>")
                                        "<junitlauncher printsummary=\"true\" haltonfailure=\"yes\">
               <classpath>
                 <pathelement path=\"${env.CLASSPATH}\"/>
                 <pathelement location=\"${test.home}/resources\"/>
                 <pathelement location=\"${classes.dir}\"/>
                 <pathelement location=\"${test.classes.dir}\"/>
               </classpath>
               <listener type=\"legacy-brief\" sendSysOut=\"true\" sendSysErr=\"true\"/>
               <testclasses outputdir=\"${test.home}/test-reports\">
                 <fork dir=\"${test.home}/../..\"/>
                 <fileset dir=\"${test.classes.dir}\"/>
               </testclasses></junitlauncher>"))))
                                ,#~(replace 'install
                                     (lambda _
                                       (copy-recursively
                                         (string-append #$base-package "/lib")
                                         (string-append #$output "/lib"))))))))))))

(define java-jte-extension-api/no-tests
  (package
    (inherit java-jte-runtime/no-tests)
    (name "java-jte-extension-api")
    (propagated-inputs (list java-jte-runtime/no-tests))
    (arguments
      `(#:jar-name "java-jte-runtime.jar"
        #:jdk ,openjdk17
        #:tests? #f ; this module has no tests
        #:source-dir "jte-extension-api/src/main/java"
        #:phases (modify-phases %standard-phases
                   (replace 'install
                     (install-from-pom "jte-extension-api/pom.xml")))))
    (synopsis "Secure and speedy templates for Java and Kotlin. This package provides the extension API")))

(define-public java-jte-extension-api
  (package
    (inherit java-jte-extension-api/no-tests)
    (native-inputs (modify-inputs (package-native-inputs java-jte-extension-api/no-tests)
                     (replace "java-jte-runtime1" java-jte-runtime)))))

(define java-jte/no-tests
  (package
    (inherit java-jte-runtime/no-tests)
    (name "java-jte")
    (propagated-inputs (list java-jte-extension-api/no-tests java-jte-runtime/no-tests))
    (arguments
      `(#:jar-name "java-jte.jar"
        #:jdk ,openjdk17
        #:tests? #f ; tests are implemented in java-jte package
        #:source-dir "jte/src/main/java"
        #:test-dir "jte/src/test"
        #:phases (modify-phases %standard-phases
                   (replace 'install
                     (install-from-pom "jte/pom.xml")))))
    (synopsis "Secure and speedy templates for Java and Kotlin")))

(define-public java-jte
  (let ((base-package java-jte/no-tests))
    (package
      (inherit base-package)
      (native-inputs (modify-inputs (package-native-inputs base-package)
                       (replace "java-jte-extension-api1" java-jte-extension-api)
                       (replace "java-jte-runtime1" java-jte-runtime)
                       (append ant-junitlauncher java-assertj-new base-package)))
      (arguments
        `(#:ant ,ant/java8
          ,@(substitute-keyword-arguments (package-arguments base-package)
              ((#:tests? _ #f) #t)
              ((#:phases _ '%standard-phases) `(modify-phases %standard-phases
                              (delete 'build)
                              (add-before 'check 'configure-check ; TODO: extract this phase for use in other packages
                                (lambda _
                                  (substitute* "build.xml"
                                    (("<junit[ >].*</junit>|<junit[[:space:]]*/>")
                                      "<junitlauncher printsummary=\"true\" haltonfailure=\"yes\">
             <classpath>
               <pathelement path=\"${env.CLASSPATH}\"/>
               <pathelement location=\"${test.home}/resources\"/>
               <pathelement location=\"${classes.dir}\"/>
               <pathelement location=\"${test.classes.dir}\"/>
             </classpath>
             <listener type=\"legacy-brief\" sendSysOut=\"true\" sendSysErr=\"true\"/>
             <testclasses outputdir=\"${test.home}/test-reports\">
               <fork dir=\"${test.home}/../..\"/>
               <fileset dir=\"${test.classes.dir}\"/>
             </testclasses></junitlauncher>"))))
                               ,#~(replace 'install
                                    (lambda _
                                      (copy-recursively
                                        (string-append #$base-package "/lib")
                                        (string-append #$output "/lib"))))))))))))

(define %java-junit-jupiter-version "5.14.1")
(define java-junit-jupiter-base-5
  (package
    (name "java-junit-platform-base")
    (version %java-junit-jupiter-version)
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/junit-team/junit-framework/archive/refs/tags/r" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0k2xb9ym5lf18cyw7g9iif9s5an4cwg82ik9by8316xi7ccvq53n"))
        (modules '((guix build utils)))
        (patches '("vendor/gradle-guix/patches/java-junit-jupiter-java-api-5.14.1.patch"))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (arguments
      `(#:phases (modify-phases %standard-phases
          (replace 'install
            (install-from-pom "pom.xml")))))
    (home-page "https://junit.org/")
    (synopsis "The programmer-friendly testing framework for Java and the JVM. This is JUnit Platform Commons module.")
    (description "Unlike previous versions of JUnit, JUnit 5 is composed of several different modules from three different sub-projects.
    JUnit 5 = JUnit Platform + JUnit Jupiter + JUnit Vintage
    - The JUnit Platform serves as a foundation for launching testing frameworks on the JVM.
    - JUnit Jupiter is the combination of the programming model and extension model for writing tests and extensions in JUnit 5.
    - JUnit Vintage provides a TestEngine for running JUnit 3 and JUnit 4 based tests on the platform.")
    (license license:epl2.0)))

(define %java-junit-platform-version (string-append "1" (string-drop %java-junit-jupiter-version 1)))
(define java-junit-platform-base-5
  (package
    (inherit java-junit-jupiter-base-5)
    ; Platform modules from JUnit 5 have major version of 1 rather than 5. This inconsistency was fixed in JUnit 6.
    (version %java-junit-platform-version)))

(define java-junit-platform-engine-5/no-tests
  (package
    (inherit java-junit-platform-base-5)
    (name "java-junit-platform-engine")
    (version %java-junit-platform-version)
    (propagated-inputs (list java-apiguardian java-junit-platform-commons-5 java-opentest4j))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-platform-base-5)
        ((#:jar-name _ #f) "junit-platform-engine.jar")
        ((#:source-dir _ #f) "junit-platform-engine/src/main")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
            (add-before 'build 'copy-resources
              (lambda _
                (copy-recursively "junit-platform-engine/src/main/resources" "build/classes")))
            (add-before 'install 'generate-pom.xml
              (generate-pom.xml "pom.xml"
                "org.junit.platform" "junit-platform-engine" ,version
                #:dependencies '(("org.apiguardian" "apiguardian-api"
                                   ,(package-version (this-package-input "java-apiguardian")))
                                 ("org.junit.platform" "junit-platform-commons"
                                   ,(package-version (this-package-input "java-junit-platform-commons")))
                                 ("org.opentest4j" "opentest4j"
                                   ,(package-version (this-package-input "java-opentest4j"))))))))))
    (synopsis "The programmer-friendly testing framework for Java and the JVM. This module provides JUnit Platform Engine API.")))

(define-public java-junit-platform-engine-5
  (let ((base-package java-junit-platform-engine-5/no-tests))
    (package
      (inherit base-package)
      (propagated-inputs (modify-inputs (package-propagated-inputs base-package)
                           (delete "java-junit-platform-commons") (append java-junit-platform-commons-5))))))

(define-public java-junit-platform-commons-5
  (package
    (inherit java-junit-platform-base-5)
    (name "java-junit-platform-commons")
    (version %java-junit-platform-version)
    (propagated-inputs (list java-apiguardian))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-platform-base-5)
        ((#:jar-name _ #f) "junit-platform-commons.jar")
        ((#:source-dir _ #f) "junit-platform-commons/src/main/java")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:test-dir _ #f) "junit-platform-commons/src/test")
        ((#:phases phases '%standard-phases)
           `(modify-phases ,phases
             (add-after 'build 'build-for-jdk9
               (lambda _
                 (mkdir-p "build/classes/META-INF/versions/9")
                 (apply invoke (string-append ,(gexp-input openjdk9 "jdk") "/bin/javac")
                   "-cp" (string-append (getenv "CLASSPATH") ":build/classes")
                   "-g"
                   "--release" "9"
                   "-d" "build/classes/META-INF/versions/9"
                   (find-files "junit-platform-commons/src/main/java9" ".+\\.java$"))
                 (invoke "ant"
                   "-Dant.executor.class=org.apache.tools.ant.helper.IgnoreDependenciesExecutor" "jar")))
            (add-before 'install 'generate-pom.xml
              (generate-pom.xml "pom.xml"
                "org.junit.platform" "junit-platform-commons" ,version
                #:dependencies '(("org.apiguardian" "apiguardian-api"
                                   ,(package-version (this-package-input "java-apiguardian"))))))))))))

(define-public java-junit-jupiter-params-5
  (package
    (inherit java-junit-jupiter-base-5)
    (name "java-junit-jupiter-params")
    (version %java-junit-jupiter-version)
    (propagated-inputs (list java-apiguardian java-junit-jupiter-java-api-5 java-univocity-parsers-sonofab1rd))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-jupiter-base-5)
        ((#:jar-name _ #f) "junit-jupiter-params.jar")
        ((#:source-dir _ #f) "junit-jupiter-params/src/main/java")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (add-before 'install 'generate-pom.xml
               (generate-pom.xml "pom.xml"
                 "org.junit.jupiter" "junit-jupiter-params" ,version
                 #:dependencies '(("org.apiguardian" "apiguardian-api"
                                    ,(package-version (this-package-input "java-apiguardian")))
                                  ("org.junit.jupiter" "junit-jupiter-api"
                                    ,(package-version (this-package-input "java-junit-jupiter-java-api")))
                                  ("com.sonofab1rd" "univocity-parsers"
                                    ,(package-version (this-package-input "java-univocity-parsers-sonofab1rd"))))))))))))

(define-public java-junit-jupiter-engine-5
  (package
    (inherit java-junit-jupiter-base-5)
    (name "java-junit-jupiter-engine")
    (version %java-junit-jupiter-version)
    (propagated-inputs (list java-apiguardian java-junit-jupiter-java-api-5 java-junit-platform-engine-5))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-jupiter-base-5)
        ((#:jar-name _ #f) "junit-jupiter-engine.jar")
        ((#:source-dir _ #f) "junit-jupiter-engine/src/main/java")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (add-before 'build 'copy-resources
               (lambda _
                 (copy-recursively "junit-jupiter-engine/src/main/resources" "build/classes")))
             (add-before 'install 'generate-pom.xml
               (generate-pom.xml "pom.xml"
                 "org.junit.jupiter" "junit-jupiter-engine" ,version
                 #:dependencies '(("org.apiguardian" "apiguardian-api"
                                    ,(package-version (this-package-input "java-apiguardian")))
                                   ("org.junit.jupiter" "junit-jupiter-api"
                                     ,(package-version (this-package-input "java-junit-jupiter-java-api")))
                                   ("org.junit.platform" "junit-platform-engine"
                                     ,(package-version (this-package-input "java-junit-platform-engine"))))))))))
    (synopsis "The programmer-friendly testing framework for Java and the JVM. This module provides JUnit Jupiter Engine.")))

(define-public java-junit-jupiter-java-api-5
  (package
    (inherit java-junit-jupiter-base-5)
    (name "java-junit-jupiter-java-api")
    (version %java-junit-jupiter-version)
    (native-inputs (list java-fasterxml-jackson-annotations java-fasterxml-jackson-core java-fasterxml-jackson-databind
                         java-fasterxml-jackson-dataformat-yaml java-jte/no-tests java-snakeyaml))
    (propagated-inputs (list java-apiguardian java-junit-platform-commons-5 java-opentest4j))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-jupiter-base-5)
        ((#:jar-name _ #f) "junit-jupiter-api.jar")
        ((#:source-dir _ #f) "junit-jupiter-api/src/main/java")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (add-before 'build 'generate-classes
               (lambda _
                 (mkdir-p "generator")
                 (copy-file "gradle/base/code-generator-model/src/main/resources/jre.yaml" "generator/jre.yaml")
                 (invoke (string-append ,(gexp-input openjdk17 "jdk") "/bin/javac")
                   "-cp" (getenv "CLASSPATH")
                   "-g"
                   "-d" "generator"
                   "gradle/plugins/code-generator/src/main/kotlin/junitbuild/generator/GenerateJreRelatedSourceCode.java"
                   "gradle/base/code-generator-model/src/main/kotlin/junitbuild/generator/model/JRE.java")
                 (invoke (string-append ,(gexp-input openjdk17 "jdk") "/bin/java")
                   "-cp" (string-append (getenv "CLASSPATH")
                           ":generator")
                   "junitbuild.generator.GenerateJreRelatedSourceCode"
                   "junit-jupiter-api/src/templates/resources/main"
                   "junit-jupiter-api/src/main/java"
                   "gradle/config/spotless/eclipse-public-license-2.0.java")))
             (add-before 'install 'generate-pom.xml
               (generate-pom.xml "pom.xml"
                 "org.junit.jupiter" "junit-jupiter-api" ,version
                 #:dependencies '(("org.apiguardian" "apiguardian-api"
                                    ,(package-version (this-package-input "java-apiguardian")))
                                   ("org.junit.platform" "junit-platform-commons"
                                     ,(package-version (this-package-input "java-junit-platform-commons")))
                                   ("org.opentest4j" "opentest4j"
                                     ,(package-version (this-package-input "java-opentest4j"))))))))))
    (synopsis "The programmer-friendly testing framework for Java and the JVM. This module provides JUnit Jupiter Java API.")))

(define-public java-junit-platform-launcher-5
  (package
    (inherit java-junit-platform-base-5)
    (name "java-junit-platform-launcher")
    (version %java-junit-platform-version)
    (propagated-inputs (list java-apiguardian java-junit-platform-engine-5))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-platform-base-5)
        ((#:jar-name _ #f) "junit-platform-launcher.jar")
        ((#:source-dir _ #f) "junit-platform-launcher/src/main")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (add-before 'build 'copy-resources
               (lambda _
                 (copy-recursively "junit-platform-launcher/src/main/resources" "build/classes")))
             (add-before 'install 'generate-pom.xml
               (generate-pom.xml "pom.xml"
                 "org.junit.platform" "junit-platform-launcher" ,version
                 #:dependencies '(("org.apiguardian" "apiguardian-api"
                                    ,(package-version (this-package-input "java-apiguardian")))
                                  ("org.junit.platform" "junit-platform-engine"
                                    ,(package-version (this-package-input "java-junit-platform-engine"))))))))))
    (synopsis "The programmer-friendly testing framework for Java and the JVM. This module provides JUnit Platform Engine API.")))

(define-public java-junit-platform-testkit-5
  (package
    (inherit java-junit-platform-base-5)
    (name "java-junit-platform-testkit")
    (version %java-junit-platform-version)
    (propagated-inputs (list java-apiguardian java-assertj-new java-junit-platform-launcher-5 java-opentest4j))
    (arguments
      (substitute-keyword-arguments (package-arguments java-junit-platform-base-5)
        ((#:jar-name _ #f) "junit-platform-testkit.jar")
        ((#:source-dir _ #f) "junit-platform-testkit/src/main")
        ((#:tests? _ #f) #f) ; tests depend on mockito 5
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (add-before 'install 'generate-pom.xml
               (generate-pom.xml "pom.xml"
                 "org.junitc.platform" "junit-platform-testkit" ,version
                 #:dependencies '(("org.apiguardian" "apiguardian-api"
                                    ,(package-version (this-package-input "java-apiguardian")))
                                   ("org.assertj" "assertj-core"
                                     ,(package-version (this-package-input "java-assertj")))
                                   ("org.junit.platform" "junit-platform-launcher"
                                     ,(package-version (this-package-input "java-junit-platform-launcher")))
                                   ("org.opentest4j" "opentest4j"
                                     ,(package-version (this-package-input "java-opentest4j"))))))))))
    (synopsis "The programmer-friendly testing framework for Java and the JVM. This module is JUnit Platform Test Kit.")))

(define-public java-minlog
  (package
    (name "java-minlog")
    (version "1.3.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/EsotericSoftware/minlog/archive/refs/tags/minlog-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0n7gx247ly9dgbdgwnhgh3r4ng7kamq95119nq7xcbifh09bhiy0"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "minlog.jar"
         #:source-dir "src"
         #:tests? #f ; no tests
         #:phases (modify-phases %standard-phases
                    (add-before 'install 'generate-pom.xml
                      (generate-pom.xml "pom.xml"
                        "com.esotericsoftware" "minlog" ,version))
                    (replace 'install
                      (install-from-pom "pom.xml")))))
    (home-page "https://github.com/EsotericSoftware/minlog")
    (synopsis "Minimal overhead Java logging")
    (description
      "MinLog is a tiny Java logging library which features:
- Zero overhead Logging statements below a given level can be automatically removed by javac at compile time. This means applications can have detailed trace and debug logging without having any impact on the finished product.
- Extremely lightweight The entire project consists of a single Java file with ~100 non-comment lines of code.
- Simple and efficient The API is concise and the code is very efficient at runtime.
")
    (license license:bsd-3)))

(define-public java-reflectasm
  (package
    (name "java-reflectasm")
    (version "1.11.9")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/EsotericSoftware/reflectasm/archive/refs/tags/reflectasm-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "06ivmq8r5rrd3cvfwzavsp7r2ddavs3m7amph5j3n5y720gb70pv"))
        (patches '("vendor/gradle-guix/patches/java-reflectasm-1.11.9-asm.patch"
                   "vendor/gradle-guix/patches/java-reflectasm-1.11.9-classloader-test.patch"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (propagated-inputs (list java-asm-9)) ; TODO: should it be 9 here?
    (arguments
      `(#:jar-name "reflectasm.jar"
         #:source-dir "src"
         #:test-dir "test"
         #:phases (modify-phases %standard-phases
                       (add-before 'check 'fix-test-dir
                         (lambda _
                           (mkdir-p "test/java")
                           (rename-file "test/com" "test/java/com")))
                       (add-before 'install 'generate-pom.xml
                         (generate-pom.xml "pom.xml"
                             "com.esotericsoftware" "reflectasm" ,version
                             #:dependencies '(("org.ow2.asm" "asm"
                                                ,(package-version (this-package-input "java-asm"))))))
                       (replace 'install
                         (install-from-pom "pom.xml")))))
    (home-page "https://github.com/EsotericSoftware/reflectasm")
    (synopsis "High performance Java reflection")
    (description
      "ReflectASM is a very small Java library that provides high performance reflection by using code generation. An access class is generated to set/get fields, call methods, or create a new instance. The access class uses bytecode rather than Java's reflection, so it is much faster. It can also access primitive fields via bytecode to avoid boxing.")
    (license license:bsd-3)))

(define-public java-kryo-2
  (package
    (name "java-kryo")
    (version "2.24.0")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/EsotericSoftware/kryo/archive/refs/tags/kryo-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0ffpkn89xzmgxbg8jzskpkikn2wqfvjhkydsagfhv79akn9j4sdb"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (propagated-inputs (list java-minlog java-objenesis java-reflectasm))
    (arguments
      `(#:jar-name "kryo.jar"
         #:source-dir "src"
         #:test-dir "test"
         #:phases (modify-phases %standard-phases
                       (add-before 'check 'fix-test-dir
                         (lambda _
                           (mkdir-p "test/java")
                           (rename-file "test/com" "test/java/com")))
                       (add-before 'install 'generate-pom.xml
                         (generate-pom.xml "pom.xml"
                           "com.esotericsoftware.kryo" "kryo" ,version ; Kryo 2 still has '.kryo' in its group name
                           #:dependencies '(("com.esotericsoftware" "reflectasm"
                                              ,(package-version (this-package-input "java-reflectasm")))
                                            ("com.esotericsoftware" "minlog"
                                              ,(package-version (this-package-input "java-minlog")))
                                            ("org.objenesis" "objenesis"
                                              ,(package-version (this-package-input "java-objenesis"))))))
                       (replace 'install
                         (install-from-pom "pom.xml")))))
    (home-page "https://github.com/EsotericSoftware/kryo")
    (synopsis "Java binary serialization and cloning: fast, efficient, automatic")
    (description
      "Kryo is a fast and efficient binary object graph serialization framework for Java. The goals of the project are high speed, low size, and an easy to use API. The project is useful any time objects need to be persisted, whether to a file, database, or over the network.")
    (license license:bsd-3)))

(define-public java-fastutil-7
  (package
    (name "java-fastutil")
    (version "7.2.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/vigna/fastutil/archive/refs/tags/" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "06adanl4h1rhih54s3288m26jn603sj0phgjnrzgrak06zzz7pyl"))
        (patches '("vendor/gradle-guix/patches/java-fastutil-7-junit.patch"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (arguments
      `(#:make-flags (list "-Dbuild.sysclasspath=last")
         #:test-target "junit"
         #:phases ,#~(modify-phases %standard-phases
                         (add-before 'build 'generate-sources
                           (lambda _
                             (setenv "CC" "gcc")
                             (invoke "make" "sources")))
                         (add-before 'check 'create-reports-dir
                           (lambda _
                             (mkdir-p "reports")))
                         (add-before 'install 'prepare-pom.xml
                           (lambda _
                             (substitute* "makefile"
                               (("; ant stage") ""))
                             (invoke "make" "stage")))
                         (replace 'install
                           (install-from-pom "pom.xml")))))
    (home-page "https://fastutil.di.unimi.it/")
    (synopsis "fastutil: Fast & compact type-specific collections for Java")
    (description "fastutil extends the Java™ Collections Framework by providing type-specific maps, sets, lists and queues with a small memory footprint and fast access and insertion; provides also big (64-bit) arrays, sets and lists, and fast, practical I/O classes for binary and text files.")
    (license (list license:asl2.0))))

(define-public java-geantyref-1
  (package
    (name "java-geantyref")
    (version "1.3.16")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/leangen/geantyref/archive/refs/tags/geantyref-v" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0021vyfb05n8qzq501f7rvqa6wbcwz7ks23cch1bngn256qq5mzx"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (arguments
      `(#:jar-name "geantyref.jar"
        #:jdk ,openjdk17
        #:source-dir "src/main"
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'patch-build.xml
                     (lambda _
                       (substitute* "build.xml"
                         (("<javac ([^>]+)>" all args)
                           (let ((release (if (string-contains args "test") "17" "8")))
                            (string-append "<javac " args " release=\"" release "\">"))))))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/leangen/geantyref")
    (synopsis "Advanced generic type reflection library with support for working with AnnotatedTypes (for Java 8+)")
    (description "This library aims to provide a simple way to analyse generic type information and dynamically create (Annotated)Type instances, all at runtime.
    A fork of the excellent GenTyRef library, adding support for working with AnnotatedTypes introduced in Java 8 plus many nifty features.")
    (license license:asl2.0)))

(define-public java-jatl
  (package
    (name "java-jatl")
    (version "0.2.3")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/agentgt/jatl/archive/refs/tags/jatl-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0z3s4zpq97rwwn2gcfkhf28sib60d1sczg682fskyq1nfdxnlvgb"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (propagated-inputs (list java-sonatype-oss-parent-pom-5))
    (arguments
      `(#:jar-name "jatl.jar"
        #:source-dir "src/main"
        #:phases ,#~(modify-phases %standard-phases
                         (add-before 'build 'copy-resources
                           (lambda _
                             (copy-recursively "src/etc" "build/classes")))
                         (replace 'install
                           (install-from-pom "pom.xml")))))
    (home-page "https://github.com/agentgt/jatl")
    (synopsis "JATL: Java Anti-Template Language")
    (description "JATL is an extremely lightweight efficient Java library that generates XHTML or XML by using an a elegant fluent styled micro DSL.")
    (license (list license:asl2.0))))

(define-public java-jcifs
  (package
    (name "java-jcifs")
    (version "1.3.19")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/ioplex/jcifs/archive/refs/tags/v"
                            version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0ggsx68rrb3pr4sa2r8qnyrdgiyyzr7p6s4mqdvc4x12bhj74bnj"))
        (patches '("vendor/gradle-guix/patches/jcifs-1.3.19-fix-compile-target.patch"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(gz|jar|tar|tgz|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-javaee-servletapi))
    (arguments
      `(#:tests? #f ; no tests in the package
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'generate-pom
                     (generate-pom.xml "pom.xml" "jcifs" "jcifs" ,version))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://www.jcifs.org/")
    (synopsis "A client library that implements the CIFS/SMB networking protocol in 100% Java.
     CIFS is the standard file sharing protocol on the Microsoft Windows platform (e.g. Map Network Drive ...).")
    (description "Beware, JCIFS has been in maintenance-mode-only for several years and although what it does support
     works fine (SMB1, NTLMv2, midlc, MSRPC and various utility classes), jCIFS does not support the newer SMB2/3
     variants of the SMB protocol which is becoming required in newer systems. And SMB1 has been deprecated in some
     of them. So if SMB1 is disabled on your network, JCIFS' file related operations will NOT work.")
    (license license:lgpl2.1+)))

(define-public java-jhighlight-codelibs
  (package
    (name "java-jhighlight")
    (version "1.1.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/codelibs/jhighlight/archive/refs/tags/jhighlight-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0ip88zv4jzq6y67gczfxk21wg02drbgisp2wrcq4rifvcs50i8r8"))
        (patches '("vendor/gradle-guix/patches/java-jhighlight-1.1.0-new-servlet-api.patch"))))
    (build-system ant-build-system) ; because java-javaee-servletapi is not mavenized
    (native-inputs (list java-javaee-servletapi ; not propagated because servletapi is supposed to be provided
                         java-junit))
    (propagated-inputs (list java-commons-io))
    (arguments
      `(#:jar-name "jhighlight.jar"
        #:source-dir "src/main"
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'copy-resources
                     (lambda _
                       (copy-recursively "src/main/resources" "build/classes")))
                   (add-before 'install 'generate-pom.xml
                     (generate-pom.xml "pom.xml"
                       "org.codelibs" "jhighlight"
                       (string-append ,version)
                       #:dependencies '(("commons-io" "commons-io"
                                          ,(package-version (this-package-input "java-commons-io"))))))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/codelibs/jhighlight")
    (synopsis "Embeddable pure Java syntax highlighting library")
    (description "JHighlight is an embeddable pure Java syntax highlighting library that supports Java, HTML, XHTML,
     XML and LZX languages and outputs to XHTML. It also supports RIFE templates tags and highlights them clearly so
      that you can easily identify the difference between your RIFE markup and the actual marked up source.
      This is a fork continuing development of jhighlight project.")
    (license (list license:cddl1.0 license:lgpl2.1+))))

(define-public java-simple-web-4
  (package
    (name "java-simple-web")
    (version "4.1.21")
    (source (origin
              (method url-fetch)
              (uri (string-append "mirror://sourceforge/simpleweb/simpleweb/" version "/simple-" version ".tar.gz"))
              (file-name (string-append name "-" version ".tar.gz"))
              (sha256 (base32 "049nfqmlgdpkki03n4iyc53fpbwlfkk1znjk4jj1xpvf1nw3zlrn"))
              (modules '((guix build utils)))
              (patches '("vendor/gradle-guix/patches/java-simple-web-4.1.21-fix-build.patch"
                         "vendor/gradle-guix/patches/java-simple-web-4.1.21-fix-tests.patch"))
              (snippet '(begin
                          (for-each delete-file
                            (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                          #t))))
    (build-system ant-build-system)
    (arguments
      `(#:build-target "build"
        #:test-target "test"
        #:phases
        (modify-phases %standard-phases
          (add-before 'install 'generate-pom
            (generate-pom.xml "pom.xml" "org.simpleframework" "simple" ,version))
          (replace 'install (install-from-pom "pom.xml")))))
    (native-inputs (list java-junit unzip))
    (home-page "https://simpleweb.sourceforge.net/")
    (synopsis "Web framework for Java")
    (description "The goal of Simple is to bring the power of simplicity to the world of server side Java.
     The primary focus of the project is to provide a truly embeddable Java based HTTP engine capable of handling
     enormous loads. Simple provides a truly asynchronous service model, request completion is driven using an internal,
     transparent, monitoring system.")
    (license license:asl2.0)))

(define-public java-jcl-over-slf4j
  (package
    (inherit java-slf4j-api)
    (name "java-jcl-over-slf4j")
    (build-system ant-build-system)
    (propagated-inputs (list java-slf4j-api))
    (native-inputs (list java-junit java-commons-logging-minimal java-slf4j-jdk14))
    (arguments
      `(#:jar-name "jcl-over-slf4j.jar"
         #:source-dir "jcl-over-slf4j/src/main"
         #:test-dir  "jcl-over-slf4j/src/test"
         #:phases ,#~(modify-phases %standard-phases
                       (add-before 'build 'copy-resources
                         (lambda _
                           (copy-recursively "jcl-over-slf4j/src/main/resources" "build/classes")))
                       (replace 'install
                         (install-from-pom "jcl-over-slf4j/pom.xml")))))
    (synopsis "JCL 1.2 implemented over SLF4J")
    (license license:asl2.0)))

(define-public java-jul-to-slf4j
  (package
    (inherit java-slf4j-api)
    (name "java-jul-to-slf4j")
    (build-system ant-build-system)
    (propagated-inputs (list java-slf4j-api))
    (arguments
      `(#:jar-name "jul-to-slf4j.jar"
         #:source-dir "jul-to-slf4j/src/main"
         #:tests? #f ; tests require a newer version of java-log4j-1.2-api 2.17.2
         #:phases ,#~(modify-phases %standard-phases
                         (add-before 'build 'copy-resources
                           (lambda _
                             (copy-recursively "jul-to-slf4j/src/main/resources" "build/classes")))
                         (replace 'install
                           (install-from-pom "jul-to-slf4j/pom.xml")))))
    (home-page "https://www.slf4j.org/legacy.html")
    (synopsis "java.util.logging to Simple logging facade for Java bridge")))

(define-public java-log4j-over-slf4j
  (package
    (inherit java-slf4j-api)
    (name "java-log4j-over-slf4j")
    (build-system ant-build-system)
    (propagated-inputs (list java-slf4j-api))
    (native-inputs (list java-junit java-log4j-api java-slf4j-jdk14))
    (arguments
      `(#:jar-name "log4j-over-slf4j.jar"
         #:source-dir "log4j-over-slf4j/src/main"
         #:test-dir  "log4j-over-slf4j/src/test"
         #:phases ,#~(modify-phases %standard-phases
                         (add-before 'build 'copy-resources
                           (lambda _
                             (copy-recursively "log4j-over-slf4j/src/main/resources" "build/classes")))
                         (replace 'install
                           (install-from-pom "log4j-over-slf4j/pom.xml")))))
    (home-page "http://www..slf4j.org/log4j-over-slf4j.html")
    (synopsis "Log4j Implemented Over SLF4J")))

(define-public java-slf4j-jdk14
  (package
    (inherit java-slf4j-api)
    (name "java-slf4j-jdk14")
    (build-system ant-build-system)
    (propagated-inputs (list java-slf4j-api))
    (native-inputs (list java-junit))
    (arguments
      `(#:jar-name "slf4j-jdk14.jar"
         #:source-dir "slf4j-jdk14/src/main"
         #:test-dir  "slf4j-jdk14/src/test"
         #:phases ,#~(modify-phases %standard-phases
                       (add-before 'build 'copy-resources
                         (lambda _
                           (copy-recursively "slf4j-jdk14/src/main/resources" "build/classes")))
                       (add-before 'check 'add-test-helpers
                         (lambda _
                           (mkdir-p "build/test-classes")
                           (apply invoke "javac"
                             "-cp" (getenv "CLASSPATH")
                             "-g"
                             "-d" "build/test-classes"
                             (find-files "slf4j-api/src/test" ".+\\.java$"))))
                       (add-before 'check 'limit-test-processors
                         (lambda _
                           ;; The initialization test starts two workers per
                           ;; processor plus four and tolerates 15 missed events.
                           (substitute* "build.xml"
                             (("<junit [^>]+>" tag)
                              (string-append tag
                               "<jvmarg value=\"-XX:ActiveProcessorCount=4\"/>")))))
                       (replace 'install
                         (install-from-pom "slf4j-jdk14/pom.xml")))))
    (home-page "https://www.slf4j.org/api/org/slf4j/jul/JDK14LoggerAdapter.html")
    (synopsis "Binding/provider for java.util.logging, also referred to as JDK 1.4 logging")
    (license license:expat)))

(define java-mina-core-2
  (package
    (name "java-mina-core")
    (version "2.2.5")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/apache/mina/archive/refs/tags/" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1xj7l4hwcg5zw8nwfq25d2vid22az7bpbf09xapw3h98w88fmfnm"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (propagated-inputs (list java-slf4j-api))
    (native-inputs (list java-easymock java-junit java-log4j-1.2-api java-mockito-1))
    (arguments
      `(#:jar-name "mina-core.jar"
         #:source-dir "mina-core/src/main"
         #:test-dir "mina-core/src/test"
         #:tests? #f ; depend on ch.qos.reload4j
         #:phases (modify-phases %standard-phases
                    (add-before 'install 'generate-pom.xml
                      ;; Because not all dependencies are mavenized. Also for some reason test dependencies are included
                      ;; in the original POM with a non-test scope.
                      (generate-pom.xml "guix-pom.xml"
                        "org.apache.mina" "mina-core" ,version
                        #:dependencies
                        '(("org.slf4j" "slf4j-api" ,(package-version (this-package-input "java-slf4j-api"))))))
                    (replace 'install
                      (install-from-pom "guix-pom.xml")))))
    (home-page "https://mina.apache.org/")
    (synopsis "Network application framework which helps users develop high performance and high scalability network applications easily.")
    (description "MINA provides an abstract event-driven asynchronous API over various transports such as TCP/IP
     and UDP/IP via Java NIO.
Apache MINA is often called:
NIO framework library,
client server framework library, or
a networking socket library")
    (license license:asl2.0)))

(define java-mina-sshd-1
  (package
    (name "java-mina-sshd")
    (version "1.7.0")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/apache/mina-sshd/archive/refs/tags/sshd-" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0jj61l4w9zj8v4b1gg8b64k4s7gkxhdsdriln2hjldsg17y9c4c1"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (native-inputs (list java-bouncycastle java-eddsa java-mina-core-2 java-tomcat))
    (propagated-inputs (list java-slf4j-api))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "mina-sshd.jar"
        #:source-dir "sshd-core/src/main"
        #:tests? #f ; test dependencies are not in Guix
        #:phases (modify-phases %standard-phases
                   (add-before 'build 'prepare-resources
                     (lambda _
                       (substitute* (find-files "sshd-core/src/main/filtered-resources" ".*")
                         (("\\$\\{pom\\.groupId\\}") "org.apache.sshd")
                         (("\\$\\{pom\\.artifactId\\}") "sshd-core")
                         (("\\$\\{pom\\.version\\}") ,version))
                       (copy-recursively "sshd-core/src/main/filtered-resources" "build/classes")))
                   (add-before 'install 'generate-pom
                     ; Don't use the original POM because its parent POM depends on Spring framework,
                     ; which is not packaged in Guix
                     (generate-pom.xml "guix-pom.xml"
                       "org.apache.sshd" "sshd-core" ,version
                       #:dependencies '(("org.slf4j" "slf4j-api"
                                          ,(package-version (this-package-input "java-slf4j-api"))))))
                   (replace 'install
                      (install-from-pom "guix-pom.xml")))))
    (home-page "https://mina.apache.org/sshd-project/")
    (synopsis "Comprehensive Java library for client- and server-side SSH.")
    (description "Apache SSHD is a 100% pure java library to support the SSH protocols on both the client and server
     side. This library can leverage Apache MINA, a scalable and high performance asynchronous IO library. SSHD does not
     really aim at being a replacement for the SSH client or SSH server from Unix operating systems, but rather provides
     support for Java based applications requiring SSH support.")
    (license license:asl2.0)))

(define-public java-opentest4j
  (package
    (name "java-opentest4j")
    (version "1.3.0")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/ota4j-team/opentest4j/archive/refs/tags/r" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1d3czx8y0iyrw3gj8gqk0pxs4ik5jyh0wjln6wg2awzcr0i9jzwd"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-junit))
    (arguments
      `(#:jar-name "opentest4j.jar"
        #:jdk ,openjdk10
        #:source-dir "src/main/java"
        #:phases (modify-phases ,(openjdk10-build-phases)
                   (add-before 'build 'patch-build.xml
                     (lambda _ ; tests require JDK10+, but the output jar should be compatible with JDK1.6
                       (substitute* "build.xml"
                         (("(<javac ([^>]+)srcdir=\"src/main/java\"([^>]+))>" _ prefix)
                           (string-append prefix " release=\"6\">")))))
                   (add-before 'install 'generate-pom.xml
                     (generate-pom.xml "pom.xml"
                       "org.opentest4j" "opentest4j" ,version))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/ota4j-team/opentest4j")
    (synopsis "Common Java exception classes to represent test failures. Maintained by the JUnit team.")
    (description "The primary goal of the project is to enable testing frameworks like JUnit, TestNG, Spock, etc. and
     third-party assertion libraries like Hamcrest, AssertJ, etc. to use a common set of exceptions that IDEs and build
     tools can support in a consistent manner across all testing scenarios -- for example, for consistent handling of
     failed assertions and failed assumptions as well as visualization of test execution in IDEs and reports.
     Currently there is a small set of errors and exceptions that is considered to be common for all testing and
     assertion frameworks.")
    (license license:asl2.0)))

(define-public java-sonatype-oss-parent-pom-5
  (hidden-package
    (package
      (inherit java-sonatype-oss-parent-pom-7)
      (version "5")
      (source (origin
                (method git-fetch)
                (uri (git-reference
                       (url "https://github.com/sonatype/oss-parents")
                       (commit (string-append "oss-parent-" version))))
                (sha256
                  (base32
                    "1zr506sfkhb9nxkzqsmdii6yy7fiw1rwd06zaclxxxyqlzlv6q17")))))))

(define %java-native-platform-0.14-version "0.14")
(define java-native-plafform-0.14-base
  (package
    (name "java-native-plafform")
    (version %java-native-platform-0.14-version)
    (build-system ant-build-system)
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/gradle/native-platform/archive/refs/tags/" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1if8h1lz8rh6gv6rrych63j2a03cfcqshb5c2973xsfs7jfrvbrr"))
        (modules '((guix build utils)))
        (patches '("vendor/gradle-guix/patches/java-native-plafform-0.14-tests.patch"))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (home-page "https://github.com/gradle/native-platform/")
    (synopsis "Native-platform: Java bindings for various native APIs")
    (description
      "A collection of cross-platform Java APIs for various native APIs. Supports OS X, Linux, Solaris and Windows.
These APIs support Java 5 and later. Some of these APIs overlap with APIs available in later Java versions.")
    (license license:asl2.0)))

(define java-native-platform-0.14/java-only
  (hidden-package (package
    (inherit java-native-plafform-0.14-base)
    (arguments
      `(#:jar-name "native-platform.jar"
         #:source-dir "src/main/java"
         #:tests? #f ; TODO
         #:phases ,#~(modify-phases %standard-phases
                       (add-after 'build 'generate-headers
                         (lambda _
                           (invoke "javah"
                             "-o" "build/classes/nativeHeaders/native.h"
                             "-classpath" "build/classes"
                             "net.rubygrapefruit.platform.internal.jni.NativeLibraryFunctions"
                             "net.rubygrapefruit.platform.internal.jni.PosixFileFunctions"
                             "net.rubygrapefruit.platform.internal.jni.PosixFileSystemFunctions"
                             "net.rubygrapefruit.platform.internal.jni.PosixProcessFunctions"
                             "net.rubygrapefruit.platform.internal.jni.PosixTerminalFunctions"
                             "net.rubygrapefruit.platform.internal.jni.TerminfoFunctions"
                             "net.rubygrapefruit.platform.internal.jni.WindowsConsoleFunctions"
                             "net.rubygrapefruit.platform.internal.jni.WindowsHandleFunctions"
                             "net.rubygrapefruit.platform.internal.jni.WindowsRegistryFunctions"
                             "net.rubygrapefruit.platform.internal.jni.WindowsFileFunctions"
                             "net.rubygrapefruit.platform.internal.jni.FileEventFunctions"
                             "net.rubygrapefruit.platform.internal.jni.PosixTypeFunctions"
                             "net.rubygrapefruit.platform.internal.jni.MemoryFunctions"
                             "net.rubygrapefruit.platform.internal.jni.OsxMemoryFunctions"
                             )))
                       (add-after 'install 'install-headers
                         (lambda _
                           (install-file
                             "build/classes/nativeHeaders/native.h"
                             (string-append #$output "/include"))))))))))

(define-public java-native-platform-linux-amd64-0.14 ; TODO: -linux-i386, -linux-i386-ncurses6
  (package
    (inherit java-native-plafform-0.14-base)
    (name "java-native-platform-linux-amd64")
    (native-inputs `(("jdk" ,icedtea-8 "jdk")
                     ("java-native-platform" ,java-native-platform-0.14/java-only)))
    (arguments
      `(#:jar-name "native-platform-linux-amd64.jar"
        #:source-dir "src/main/java"
        #:tests? #f ; TODO
        #:phases ,#~(modify-phases %standard-phases
                       (replace 'build
                         (lambda* (#:key inputs #:allow-other-keys)
                           (let ((jdk (assoc-ref inputs "jdk"))
                                  (package-dir "build/classes/net/rubygrapefruit/platform/linux-amd64"))
                             ;; These command line arguments can be reproduced by calling:
                             ;; ./gradlew assembleDependentsNativePlatformLinux_amd64SharedLibrary --no-build-cache \
                             ;;   --no-daemon --debug > console.log
                             ;; and checking lines around '/options.txt' substrings and looking at these options files
                             ;; themselves.
                             (mkdir-p "native-build")
                             (for-each
                               (lambda (source-file)
                                 (invoke "g++"
                                   "-x" "c++"
                                   "-c"
                                   "-fPIC"
                                   "-I" (string-append jdk "/include")
                                   "-I" (string-append jdk "/include/linux")
                                   "-D_FILE_OFFSET_BITS=64"
                                   "-I" (string-append (assoc-ref inputs "java-native-platform") "/include")
                                   "-I" "src/shared/headers"
                                   "-m64"
                                   source-file
                                   "-o" (string-append "native-build/" (basename source-file) ".o")))
                               (append
                                 (find-files "src/shared/cpp" ".+")
                                 (find-files "src/main/cpp" ".+")))

                             (mkdir-p package-dir)
                             (apply invoke "g++" `("-shared" 
                                                    "-Wl,-soname,libnative-platform.so"
                                                    "-o" ,(string-append package-dir "/libnative-platform.so")
                                                    ,@(find-files "native-build" ".+\\.o$")
                                                    "-m64"))

                             (invoke "ant" "-Dant.executor.class=org.apache.tools.ant.helper.IgnoreDependenciesExecutor"
                               "manifest" "jar"))))
                      (add-before 'install 'generate-pom.xml
                        (generate-pom.xml "pom.xml"
                          "net.rubygrapefruit" "native-platform-linux-amd64" #$%java-native-platform-0.14-version))
                      (replace 'install
                        (install-from-pom "pom.xml")))))
      (description (string-append (package-description java-native-plafform-0.14-base)
                     "This package provides supporting native code."))))

(define-public java-native-platform-linux-amd64-ncurses6-0.14
  (package
    (inherit java-native-plafform-0.14-base)
    (name "java-native-platform-linux-amd64-ncurses6")
    (native-inputs `(("jdk" ,icedtea-8 "jdk")
                     ("java-native-platform" ,java-native-platform-0.14/java-only)
                     ("ncurses" ,ncurses)))
    (arguments
      `(#:jar-name "native-platform-linux-amd64-ncurses6.jar"
        #:source-dir "src/main/java"
        #:tests? #f ; TODO
        #:phases ,#~(modify-phases %standard-phases
                       (replace 'build
                         (lambda* (#:key inputs #:allow-other-keys)
                           (let ((jdk (assoc-ref inputs "jdk"))
                                  (package-dir "build/classes/net/rubygrapefruit/platform/linux-amd64-ncurses6"))
                             ;; These command line arguments can be reproduced by calling:
                             ;; ./gradlew nativePlatformCursesLinux_amd64_ncurses6SharedLibrary --no-build-cache \
                             ;;   --no-daemon --debug > console.log
                             ;; and checking lines around '/options.txt' substrings and looking at these options files
                             ;; themselves.
                             (mkdir-p "native-build")
                             (for-each
                               (lambda (source-file)
                                 (invoke "g++"
                                   "-x" "c++"
                                   "-c"
                                   "-fPIC"
                                   "-I" (string-append jdk "/include")
                                   "-I" (string-append jdk "/include/linux")
                                   "-D_FILE_OFFSET_BITS=64"
                                   "-I" (string-append (assoc-ref inputs "java-native-platform") "/include")
                                   "-I" "src/shared/headers"
                                   "-m64"
                                   source-file
                                   "-o" (string-append "native-build/" (basename source-file) ".o")))
                               (append
                                 (find-files "src/shared/cpp" ".+")
                                 (find-files "src/curses/cpp" ".+")))

                             (mkdir-p package-dir)
                             (apply invoke "g++" `("-shared" 
                                                    "-Wl,-soname,libnative-platform-curses.so"
                                                    "-o" ,(string-append package-dir "/libnative-platform-curses.so")
                                                    ,@(find-files "native-build" ".+\\.o$")
                                                    "-lncurses"
                                                    "-m64"))

                             (invoke "ant" "-Dant.executor.class=org.apache.tools.ant.helper.IgnoreDependenciesExecutor"
                               "manifest" "jar"))))
                      (add-before 'install 'generate-pom.xml
                        (generate-pom.xml "pom.xml"
                          "net.rubygrapefruit" "native-platform-linux-amd64-ncurses6"
                          #$%java-native-platform-0.14-version))
                      (replace 'install
                        (install-from-pom "pom.xml")))))
      (description (string-append (package-description java-native-plafform-0.14-base)
                     "This package provides supporting native code."))))

(define java-native-platform-0.14
  (package
    (inherit java-native-plafform-0.14-base)
    (native-inputs (list ant-junitlauncher groovy-ant-fixed groovy-fixed groovy-spock-junit4
                         java-native-platform-0.14/java-only))
    (propagated-inputs (list java-native-platform-linux-amd64-0.14 java-native-platform-linux-amd64-ncurses6-0.14))
    (arguments
      `(#:ant ,ant/java8 ; required for ant-junitlauncher
        #:jar-name "force-build.xml-creation"
        #:jdk ,openjdk10
        #:phases (modify-phases ,(openjdk10-build-phases)
                   (replace 'build
                     (lambda _
                       (copy-recursively
                         (string-append ,(this-package-native-input "java-native-plafform"))
                         "build")))
                   (add-before 'check 'configure-check-for-groovy
                     (lambda _
                       (substitute* "build.xml"
                         (("<javac ([^>]+)>(([^/]+(/[^j])?)*)</javac>" all args body)
                           (string-append
                             "<taskdef name=\"groovyc\" classname=\"org.codehaus.groovy.ant.Groovyc\" classpathref=\"classpath\"/>"
                             "<groovyc " args " fork=\"true\">"
                             body
                             "<javac debug=\"true\" " args ">"
                             body
                             "</javac></groovyc>")))))
                   (add-before 'check 'configure-check-for-junit5 ; TODO: extract this phase for use in other packages
                     (lambda _
                       (substitute* "build.xml"
                         (("<junit[ >].*</junit>|<junit[[:space:]]*/>")
                           "<junitlauncher printsummary=\"true\" haltonfailure=\"yes\">
  <classpath>
    <pathelement path=\"${env.CLASSPATH}\"/>
    <pathelement location=\"${test.home}/resources\"/>
    <pathelement location=\"${classes.dir}\"/>
    <pathelement location=\"${test.classes.dir}\"/>
  </classpath>
  <listener type=\"legacy-brief\" sendSysOut=\"true\" sendSysErr=\"true\"/>
  <testclasses outputdir=\"${test.home}/test-reports\">
    <fork dir=\"${test.home}/../..\"/>
    <fileset dir=\"${test.classes.dir}\"/>
  </testclasses></junitlauncher>"))))
                   (add-before 'install 'generate-pom.xml
                     (generate-pom.xml "pom.xml"
                       "net.rubygrapefruit" "native-platform" ,%java-native-platform-0.14-version
                       #:dependencies
                         '(("net.rubygrapefruit" "native-platform-linux-amd64"
                             ,(package-version (this-package-input "java-native-platform-linux-amd64")))
                           ("net.rubygrapefruit" "native-platform-linux-amd64-ncurses6"
                             ,(package-version (this-package-input "java-native-platform-linux-amd64-ncurses6"))))))
                   (replace 'install
                     (install-from-pom "pom.xml")))))))

(define-public java-nekohtml
  (package
    (name "java-nekohtml")
    (version "1.9.22")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/codelibs/nekohtml/archive/refs/tags/nekohtml-"
                            version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256
          (base32 "1c1b60fagybk3f0jj9fimvgfd14yinlsmnw2lghbas1z6cadqgpn"))
        (patches '("vendor/gradle-guix/patches/nekohtml-fix-tests.patch" "vendor/gradle-guix/patches/nekohtml-xerces-latest.patch"))
        (modules '((guix build utils)))
        (snippet '(delete-file-recursively "lib"))))
    (build-system ant-build-system)
    (native-inputs (list java-junit java-jaxp))
    (propagated-inputs (list java-xerces))
    (arguments
      `(#:test-target "test"
        #:phases (modify-phases %standard-phases
                      (add-before 'build 'provide-xerces
                        (lambda _
                          (install-file
                            (string-append ,java-xerces  "/share/java/xercesImpl.jar")
                            "lib/xerces-latest")))
                      (add-before 'install 'remove-extra-jars
                        (lambda _
                          (delete-file "build/lib/nekohtmlSamples.jar")
                          (delete-file-recursively "lib")))
                      (replace 'install (install-from-pom "pom.xml")))))
    (home-page "https://nekohtml.sourceforge.net/")
    (synopsis "A simple HTML scanner and tag balancer that enables application programmers to parse HTML documents and
     access the information using standard XML interfaces.")
    (description
      "The parser can scan HTML files and \"fix up\" many common mistakes that human (and computer) authors make in
       writing HTML documents. NekoHTML adds missing parent elements; automatically closes elements with optional end
       tags; and can handle mismatched inline element tags. NekoHTML is written using the Xerces Native Interface (XNI)
       that is the foundation of the Xerces2 implementation. This enables you to use the NekoHTML parser with existing
       XNI tools without modification or rewriting code.")
    (license license:asl2.0)))

(define %java-parboiled-version "1.4.0") ; last version to officially support Java 8 
(define-public java-parboiled-core-1.4.0
  (package
    (name "java-parboiled-core")
    (version %java-parboiled-version)
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/sirthias/parboiled/archive/refs/tags/" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "0gms693359fhajdbjhd0ygk6gy38xkvnmpkw6967xn5m94hnl9vk"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (native-inputs (list java-testng))
    (arguments
      `(#:jar-name "parboiled-core.jar"
        #:make-flags (list "-Dant.build.javac.target" "1.7"
                           "-Dant.build.javac.source" "1.7")
        #:source-dir "parboiled-core/src/main/java"
        #:test-dir "parboiled-core/src/test"
        #:phases (modify-phases %standard-phases
                   (add-before 'check 'remove-scala-test-dependents
                     (lambda _
                       (delete-file "parboiled-core/src/test/java/CoreTest.java")))
                   (add-before 'check 'add-testng
                     (lambda _
                       (substitute* "build.xml"
                         (("<junit [^>]+>") "<taskdef resource=\"testngtasks\" classpathref=\"classpath\"/><testng haltonfailure=\"true\">")
                         (("<batchtest[^>]*><fileset[^>]*>.*</fileset></batchtest>")
                           "<classfileset dir=\"${test.classes.dir}\"><include name=\"**/*Test.class\" /><exclude name=\"**/Abstract*.class\" /></classfileset>")
                         (("</junit>") "</testng>"))
                       (substitute* "build.xml"
                         (("(<testng[^>]*>.*)<formatter[^>]*/>(.*</testng>)" _ prefix suffix)
                           (string-append prefix suffix)))))
                   (add-before 'install 'create-pom
                     (generate-pom.xml "pom.xml" "org.parboiled" "parboiled-core" ,version))
                   (replace 'install
                     (install-from-pom "pom.xml")))))
    (home-page "https://github.com/sirthias/parboiled/")
    (synopsis "Parboiled parsing library - Core module")
    (description "Elegant parsing in Java and Scala - lightweight, easy-to-use, powerful.")
    (license license:asl2.0)))

(define-public java-parboiled-1.4.0
  (package
    (inherit java-parboiled-core-1.4.0)
    (name "java-parboiled")
    (version %java-parboiled-version)
    (propagated-inputs (list java-asm-9 java-asm-analysis-9 java-asm-tree-9 java-asm-util-9 java-parboiled-core-1.4.0))
    (arguments
      (substitute-keyword-arguments (package-arguments java-parboiled-core-1.4.0)
        ((#:jar-name _ #f) "parboiled.jar")
        ((#:source-dir _ #f) "parboiled-java/src/main/java")
        ((#:test-dir _ #f) "parboiled-java/src/test")
        ((#:phases phases '%standard-phases)
          `(modify-phases ,phases
             (replace 'remove-scala-test-dependents
               (lambda _
                 (delete-file "parboiled-java/src/test/java/JavaTest.java")))
             (add-before 'check 'enable-debug-for-compile-tests
               (lambda _
                 (substitute* "build.xml"
                   (("(<target [^>]*name=\"compile-tests\">.*<javac [^>]*)(>.*</target><target [^>]*name=\"check\")" _ prefix suffix)
                     (string-append prefix " debug=\"true\" " suffix)))))
             (replace 'create-pom
               (generate-pom.xml "pom.xml" "org.parboiled" "parboiled-java" ,version
                 #:dependencies '(("org.parboiled" "parboiled-core"
                                   ,(package-version (this-package-input "java-parboiled-core")))
                                   ("org.ow2.asm" "asm"
                                     ,(package-version (this-package-input "java-asm")))
                                   ("org.ow2.asm" "asm-tree"
                                     ,(package-version (this-package-input "java-asm-tree")))
                                   ("org.ow2.asm" "asm-analysis"
                                     ,(package-version (this-package-input "java-asm-analysis")))
                                   ("org.ow2.asm" "asm-util"
                                     ,(package-version (this-package-input "java-asm-util"))))))))))
    (synopsis "Parboiled parsing library")))

(define-public java-pegdown
  (package
    (name "java-pegdown")
    (version "1.6.0")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/sirthias/pegdown/archive/refs/tags/" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "18y97gvsvpqc9i7wvrq5zs2ir8ycd7f1igz6qgibrhw14i118xmx"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (propagated-inputs (list java-parboiled-1.4.0))
    (arguments
      `(#:jar-name "pegdown.jar"
         #:make-flags (list "-Dant.build.javac.target" "1.6"
                            "-Dant.build.javac.source" "1.6")
         #:source-dir "src/main/java"
         #:tests? #f ; Tests depend on Scala
         #:phases (modify-phases %standard-phases
                    (add-before 'build 'enable-debug-symbols
                      (lambda _
                        (substitute* "build.xml"
                          (("(<javac [^>]*)(>)" _ prefix suffix) (string-append prefix " debug=\"true\" " suffix)))))
                    (add-before 'install 'create-pom
                      (generate-pom.xml "pom.xml" "org.pegdown" "pegdown" ,version
                        #:dependencies '(("org.parboiled" "parboiled-java"
                                          ,(package-version (this-package-input "java-parboiled"))))))
                    (replace 'install
                      (install-from-pom "pom.xml")))))
    (home-page "https://github.com/sirthias/pegdown/")
    (synopsis "Java 1.6+ library providing a clean and lightweight markdown processor")
    (description "pegdown is a pure Java library for clean and lightweight Markdown processing based on a parboiled PEG parser.
pegdown is nearly 100% compatible with the original Markdown specification and fully passes the original Markdown test suite.")
    (license license:asl2.0)))

(define-public java-univocity-output-tester
  (package
    (name "java-univocity-output-tester")
    (version "3.0")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/univocity/univocity-output-tester/archive/refs/tags/v" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1qa9kr73flsbpkdv69b0xywpxsqzdb4sslqskmwwqdxgqw3hzxhj"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "univocity-output-tester.jar"
         #:make-flags (list "-Dant.build.javac.target" "1.6"
                            "-Dant.build.javac.source" "1.6")
         #:tests? #f ; no tests in the package
         #:phases (modify-phases %standard-phases
                    (replace 'install
                      (install-from-pom "pom.xml")))))
    (home-page "https://github.com/univocity/univocity-output-tester/")
    (synopsis "Simple project to validate expected outputs of test cases that produce data samples")
    (description "Helps you validate the expected results of test cases that produce data samples and non-trivial
     outputs, such as XML, CSV, collections and arrays, etc.
     It enforces a consistent and organized testing structure and enables you to easily see what is going on with your
     tests if you want to.")
    (license license:asl2.0)))

(define-public java-univocity-parsers-sonofab1rd
  (package
    (name "java-univocity-parsers-sonofab1rd")
    (version "2.10.2")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/sonofab1rd/univocity-parsers/archive/refs/tags/v" version ".tar.gz"))
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "157hvra9jnzs2kzgais2ffr6qj99646dbpjhxkk3h9q46aj5s6cq"))
        (patches '("vendor/gradle-guix/patches/java-univocity-parsers-sonafab1rd-remove-h2.patch"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (native-inputs (list java-testng java-univocity-output-tester))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "univocity-parsers-sonofab1rd.jar"
         #:make-flags (list "-Dant.build.javac.target" "1.6"
                            "-Dant.build.javac.source" "1.6")
         #:phases (modify-phases %standard-phases
                    (add-before 'check 'prepare-testng
                      (lambda _
                        (substitute* "build.xml"
                          (("<junit [^>]+>") "<taskdef resource=\"testngtasks\" classpathref=\"classpath\"/><testng haltonfailure=\"true\">")
                          (("<batchtest[^>]*><fileset[^>]*>.*</fileset></batchtest>")
                            "<classfileset dir=\"${test.classes.dir}\"/>")
                          (("</junit>") "</testng>"))
                        (substitute* "build.xml"
                          (("(<testng[^>]*>.*)<formatter[^>]*/>(.*</testng>)" _ prefix suffix)
                            (string-append prefix suffix)))))
                    (replace 'install
                      (install-from-pom "pom.xml")))))
    (home-page "https://github.com/sonofab1rd/univocity-parsers/")
    (synopsis "Suite of extremely fast and reliable parsers for handling different file formats for Java")
    (description "Provides a consistent interface for handling different file formats, and a solid framework for
     the development of new parsers. This is a fork continuing development of univocity-parsers project.")
    (license license:asl2.0)))

; TODO: (define js-jquery-1
;  (package
;    (name "js-jquery")
;    (version "1.12.4")
;    (source
;      (origin
;        (method url-fetch)
;        (uri (string-append "https://github.com/jquery/jquery/archive/refs/tags/" version ".tar.gz"))
;        (file-name (string-append "jquery-" version ".tar.gz"))
;        (sha256 (base32 "0y2i2akkq2p956594q0cxn68rk1vr417z7zmijifqp44skg8najj"))
;        (modules '((guix build utils)))
;        (snippet '(begin
;                    (delete-file-recursively "dist")
;                    (delete-file-recursively "external")))))
;    (build-system node-build-system)
;    (home-page "https://jquery.com/")
;    (synopsis "jQuery is a fast, small, and feature-rich JavaScript library")
;    (description "jQuery makes things like HTML document traversal and manipulation, event handling, animation, and Ajax
;     much simpler with an easy-to-use API that works across a multitude of browsers.")
;    (license license:expat)))

(define-public js-jquery-tiptip
  (package
    (name "js-jquery-tiptip")
    (version "1.3")
    (source
      (origin
        (method url-fetch)
        (uri "https://github.com/drewwilson/TipTip/archive/f4d2b6c9c9503857ce56bbb354c012f72722724a.tar.gz")
        (file-name (string-append name "-" version ".tar.gz"))
        (sha256 (base32 "1hra6v2pmkcq30v7lvjlkh3d8slcjnm9d6bgb0z2pw6daif4cm6p"))
        (modules '((guix build utils)))
        (snippet '(delete-file "jquery.tipTip.minified.js"))))
    (native-inputs (list esbuild))
    (build-system gnu-build-system)
    (arguments
      `(#:phases
         (modify-phases %standard-phases
           (delete 'check)
           (delete 'configure)
           (delete 'install)
           (add-before 'build 'patch-header-to-be-preserved
             (lambda _
               (substitute* "jquery.tipTip.js"
                 (("/\\*") "/*!"))))
           (replace 'build
             (lambda* (#:key inputs outputs #:allow-other-keys)
               (let ((esbuild (string-append (assoc-ref inputs "esbuild")
                                "/bin/esbuild"))
                      (target (string-append (assoc-ref outputs "out")
                                "/share/javascript/" ,name)))
                 (invoke esbuild
                   "--minify"
                   "--target=chrome5,firefox3,ie8" ; Browser versions back in 2010
                   (string-append "--outfile=" target "/jquery.tipTip.minified.js")
                   "jquery.tipTip.js")))))))
    (home-page "https://github.com/drewwilson/TipTip")
    (synopsis "jQuery Plug-In for creating a custom tooltip to replace the default browser tooltip")
    (description "This plug-in is extremely lightweight and very smart in
that it detects the edges of the browser window and will make sure
the tooltip stays within the current window size. As a result the
tooltip will adjust itself to be displayed above, below, to the left 
or to the right depending on what is necessary to stay within the
browser window. It is completely customizable as well via CSS.")
    (license (list license:expat license:gpl1+))))

(define groovy-ant-fixed
  (let ((original-groovy-ant (lookup-package-input groovy-fixed "groovy-ant")))
    (package
      (inherit original-groovy-ant)
      (source (origin
                (inherit (package-source original-groovy-ant))
                (patches
                  (append (origin-patches (package-source original-groovy-ant))
                    (list "vendor/gradle-guix/patches/groovy-fix-groovyc-classpath.patch"))))))))

(define-public maven-sonatype-polyglot-common
  (package
    (name "maven-sonatype-polyglot-common")
    ; Version here uses the day before the day of the next commit. This is because any release between those two days
    ; (bounds included) would be same, so the latest possible date of the needed release is used.
    (version "0.8-20100327")
    (source
      (origin
        (method git-fetch)
        (uri (git-reference
               ; Currently the source is only available on Software Heritage and only from forks. Originally it was
               ; hosted at https://github.com/sonatype/maven-polyglot which no longer exist, not even as an archive at
               ; Software Heritage, though there are some pages on Web Archive. Debian originally fetched the source
               ; (albeit a different revision) from https://github.com/tobrien/maven-polyglot, and while that repository
               ; no longer exist either, it is still available at Software Heritage.
               ; Commit used here is the newest commit that has datetime lessthan-or-equal to the snapshot used in
               ; Gradle. Also existence of this commit can be verified both against Web Archive and tobrien's repository
               ; on Software Heritage (on branch refs/heads/master).
               ;(url "https://example.org")
               (url "https://github.com/mkmik/polyglot-maven.git") ; workaround SWH download being broken on my system (see https://codeberg.org/guix/guix/issues/3590 )
               (commit "64de179becc3ed324daab72f7238df1404723672"))) ; Please update the comment above when you change the commit
        (file-name (git-file-name name version))
        (sha256 (base32 "1lji0pjgcf16yqk6fj5r9n20q6872wr82rbzh0d22hdfrdfp1z9n"))
        (patches (list "vendor/gradle-guix/patches/maven-sonatype-polyglot-0.8-update-maven.patch"
                       "vendor/gradle-guix/patches/maven-sonatype-polyglot-0.8-fix-tests.patch"
                       "vendor/gradle-guix/patches/maven-sonatype-polyglot-0.8-groovy-2.4.patch"
                       "vendor/gradle-guix/patches/maven-sonatype-polyglot-0.8-package-version.patch"
                       "vendor/gradle-guix/patches/maven-sonatype-polyglot-0.8-provided-groovy-dependency.patch"))
        (modules '((guix build utils)))
        (snippet `(substitute* (find-files "." ".*pom\\.xml$|.*\\.java$")
            (("\\$\\{GUIX_PACKAGE_VERSION\\}") ,version)))
        ))
    ; TODO: Prevent propagating slf4j dependencies from maven packages and make them propagated-inputs:
    (native-inputs (list groovy-ant-fixed groovy-fixed maven-embedder maven-3.0-model-builder-fixed tar unzip))
    (propagated-inputs (list maven-sonatype-polyglot-parent-pom))
    (build-system ant-build-system)
    (arguments
      `(#:jar-name "lib.jar"
         #:jdk ,openjdk9 ; to compile and run tests with groovy
         #:make-flags (list "-Dant.build.javac.target" "1.7"
                            "-Dant.build.javac.source" "1.7")
         #:source-dir "pmaven-common/src/main"
         #:test-dir  "pmaven-common/src/test"
         #:test-include (list "**/*Test.class")
         #:test-exclude (list "**/Abstract*.class" "**/Test*.class")
         #:phases ,#~(modify-phases %standard-phases
                       (add-after 'build 'generate-metadata
                         (lambda* (#:key source-dir #:allow-other-keys)
                           (use-modules (srfi srfi-1))
                           (invoke "java"
                             "-cp" (string-append
                                     (getenv "CLASSPATH") ":"
                                     "build/classes" ":"
                                     (string-join
                                       (append-map
                                         (lambda (path) (find-files path ".+\\.jar"))
                                         (list ; TODO How to generate this list of paths using package-propagated-inputs?
                                           #$java-commons-cli #$java-guava #$java-jdom2
                                           #$java-plexus-component-metadata #$java-plexus-container-default-1.7
                                           #$java-plexus-classworlds #$java-plexus-cli #$java-plexus-utils
                                           #$java-geronimo-xbean-reflect #$java-qdox))
                                       ":"))
                             "org.codehaus.plexus.metadata.PlexusMetadataGeneratorCli"
                             "--source" source-dir
                             "--output" "build/classes/META-INF/plexus/components.xml"
                             "--classes" "build/classes"
                             "--descriptors" "build/classes/META-INF")
                           (invoke "ant" "-Dant.executor.class=org.apache.tools.ant.helper.IgnoreDependenciesExecutor" "jar")))
                       (add-before 'check 'prepare-tests
                         (lambda _
                           (substitute* "build.xml"
                             (("<javac ([^>]+)>(([^/]+(/[^j])?)*)</javac>" all args body)
                               (string-append
                                  "<taskdef name=\"groovyc\" classname=\"org.codehaus.groovy.ant.Groovyc\" classpathref=\"classpath\"/>"
                                  "<groovyc " args " fork=\"true\">"
                                  body
                                  "<javac debug=\"true\" " args ">"
                                  body
                                  "</javac></groovyc>"))
                             (("(<fileset [^>]*dir=\")\\$\\{test\\.home\\}[^\">]*(\"[^>]*>)" _ prefix suffix)
                               (string-append prefix "${test.classes.dir}" suffix)))))
                       (replace 'install
                         (install-from-pom "pmaven-common/pom.xml")))))
    (home-page "https://web.archive.org/web/20100706134238/http://polyglot.sonatype.org/")
    (synopsis "Support alternative markup for Apache Maven POM files. Please note, this is an obsolete version of Polyglot.")
    (description "A library allowing to write Maven POMs in JVM and DSL languages.
    WARNING: This version of Polyglot no longer exists, not even as a Git repository. Please consider using Takari's
    Polyglot for Maven for new projects or packages instead.")
    (license license:asl2.0)))

(define-public maven-sonatype-polyglot-parent-pom
  (hidden-package
    (package
      (inherit maven-sonatype-polyglot-common)
      (inputs '())
      (native-inputs '())
      (propagated-inputs '())
      (build-system ant-build-system)
      (arguments
        `(#:tests? #f
           #:phases
           (modify-phases %standard-phases
             (delete 'configure)
             (delete 'build)
             (replace 'install
               (install-pom-file "pom.xml"))))))))

(define-public maven-sonatype-polyglot-groovy
  (package
    (inherit maven-sonatype-polyglot-common)
    (name "maven-sonatype-polyglot-groovy")
    (native-inputs (list groovy-ant-fixed groovy-fixed maven-embedder maven-3.0-model-builder-fixed))
    (propagated-inputs (list maven-sonatype-polyglot-parent-pom maven-sonatype-polyglot-common))
    (arguments
      `(#:jar-name "lib.jar"
         #:jdk ,openjdk9 ; same as groovy
         #:source-dir "pmaven-groovy/src/main"
         #:test-dir  "pmaven-groovy/src/test"
         #:test-include (list "**/*Test.class")
         #:test-exclude (list "**/Abstract*.class" "**/Test*.class")
         #:phases ,#~(modify-phases %standard-phases
                       (add-after 'build 'generate-metadata
                         (lambda* (#:key source-dir #:allow-other-keys)
                           (use-modules (srfi srfi-1))
                           (invoke "java"
                             "-cp" (string-append
                                     (getenv "CLASSPATH") ":"
                                     "build/classes" ":"
                                     (string-join
                                       (append-map
                                         (lambda (path) (find-files path ".+\\.jar"))
                                         (list ; TODO How to generate this list of paths using package-propagated-inputs?
                                           #$java-commons-cli #$java-guava #$java-jdom2
                                           #$java-plexus-component-metadata #$java-plexus-container-default-1.7
                                           #$java-plexus-classworlds #$java-plexus-cli #$java-plexus-utils
                                           #$java-geronimo-xbean-reflect #$java-qdox))
                                       ":"))
                             "org.codehaus.plexus.metadata.PlexusMetadataGeneratorCli"
                             "--source" source-dir
                             "--output" "build/classes/META-INF/plexus/components.xml"
                             "--classes" "build/classes"
                             "--descriptors" "build/classes/META-INF")
                           (invoke "ant" "-Dant.executor.class=org.apache.tools.ant.helper.IgnoreDependenciesExecutor" "jar")))
                       (add-before 'build 'patch-build.xml
                         (lambda _
                           (substitute* "build.xml"
                             (("<javac ([^>]+)>(([^/]+(/[^j])?)*)</javac>" all args body)
                               (string-append
                                 "<taskdef name=\"groovyc\" classname=\"org.codehaus.groovy.ant.Groovyc\" classpathref=\"classpath\"/>"
                                 "<groovyc " args " fork=\"true\">"
                                 body
                                 "<javac debug=\"true\" " args ">"
                                 body
                                 "</javac></groovyc>"))
                             (("(<fileset [^>]*dir=\")\\$\\{test\\.home\\}[^\">]*(\"[^>]*>)" _ prefix suffix)
                               (string-append prefix "${test.classes.dir}" suffix)))))
                       (replace 'install
                         (install-from-pom "pmaven-groovy/pom.xml")))))
    (synopsis "Support alternative markup for Apache Maven POM files. This package provides Groovy DSL. Please check the package description before using.")))

(define common-gradle-patches
  (list "vendor/gradle-guix/patches/gradle-4.5.1-04116-junitplatform.diff"
        "vendor/gradle-guix/patches/gradle-4.5.1-06013-groovy-2.4.patch" "vendor/gradle-guix/patches/gradle-4.5.1-06669-spock.diff" ; TODO: compact these sets having redundant patches into diffs, and then compare with originals
        "vendor/gradle-guix/patches/gradle-4.5.1-06682-groovy-2.5-1.patch" "vendor/gradle-guix/patches/gradle-4.5.1-06692part-java-8.diff"
        "vendor/gradle-guix/patches/gradle-4.5.1-06799-groovy-2.5-2.patch" "vendor/gradle-guix/patches/gradle-4.5.1-06728part-commons.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-06728part-fix-reports.patch" "vendor/gradle-guix/patches/gradle-4.5.1-07245-groovy-2.5-4.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-09356-asm.patch" "vendor/gradle-guix/patches/gradle-4.5.1-12432-groovy-2.5-5.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-14378-jetty-1.diff" "vendor/gradle-guix/patches/gradle-4.5.1-15582-spock.diff"
        "vendor/gradle-guix/patches/gradle-4.5.1-15710-spock.diff" "vendor/gradle-guix/patches/gradle-4.5.1-16193-groovy-3-2.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-16637-spock.patch" "vendor/gradle-guix/patches/gradle-4.5.1-26150-ivy.diff"
        "vendor/gradle-guix/patches/gradle-4.5.1-jetty-2.diff" "vendor/gradle-guix/patches/gradle-4.5.1-guava.patch" "vendor/gradle-guix/patches/gradle-4.5.1-kryo.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-type-inference-fix.patch" "vendor/gradle-guix/patches/gradle-4.5.1-unshaded-groovy.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-default-methods.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-dekotlinize-build-files.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-disable-minifying.patch" ; so that Guix link optimization works
        "vendor/gradle-guix/patches/gradle-4.5.1-jcifs-new-coordinates.patch" "vendor/gradle-guix/patches/gradle-4.5.1-jhighlight-new.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-guix-dependencies.patch" "vendor/gradle-guix/patches/gradle-4.5.1-local-repository.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-maven-dependencies.patch" "vendor/gradle-guix/patches/gradle-4.5.1-no-remote-cache.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-remove-complex-dependencies.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-remove-kotlin-dsl.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-reproducible-artifacts.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-symlink-during-install.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-xmlunit-2.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-additional-spock.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-fix-tests.patch"
        "vendor/gradle-guix/patches/gradle-4.5.1-groovy-3-4-junit-for-spock.patch"
    ))
(define gradle-bootstrap-with-ant
  (package
    (name "gradle-bootstrap-with-ant")
    (version "4.5.1")
    (source
      (origin
        (method url-fetch)
        (uri (string-append "https://github.com/gradle/gradle/archive/refs/tags/v" version ".tar.gz"))
        (file-name (string-append "gradle-" version ".tar.gz"))
        (sha256 (base32 "03yaq6kkdk5akjl5is0rmkdqhg1jfhp1mbv9jzpmjrs53z1hsxlw"))
        (patches `(,@common-gradle-patches
                    "vendor/gradle-guix/patches/gradle-bootstrap-4.5.1-single-jar.patch"))
        (modules '((guix build utils)))
        (snippet '(begin
                    (for-each delete-file
                      (find-files "." ".*\\.(a|class|exe|jar|so|zip)$"))
                    #t))))
    (build-system ant-build-system)
    (propagated-inputs
      (list groovy-ant-fixed groovy-fixed
            java-asm-9 java-asm-commons-9
            java-apache-ivy java-bouncycastle java-commons-collections java-commons-compress-no-pack200
            java-commons-io java-commons-lang java-commons-logging-minimal
            java-fastutil-7 java-gson java-jansi-1 java-jatl java-jcifs java-jgit java-jsr305 java-jul-to-slf4j
            java-junit-platform-launcher-5 java-httpcomponents-httpclient java-httpcomponents-httpcore
            java-kryo-2 java-native-platform-0.14 java-nekohtml java-slf4j-api java-testng
            java-sonatype-aether-api-1.13 maven-sonatype-polyglot-common maven-sonatype-polyglot-groovy
            (fix-maven-3.0 maven-3.0-compat)))
    (arguments
      `(#:jdk ,openjdk9 ; same as groovy
         #:jar-name "gradle.jar"
         #:source-dir "merged-src/src/main"
         #:tests? #f ; too many dependencies are removed in this partial bootstrap build for tests to work
         #:phases (modify-phases %standard-phases
                    (add-after 'unpack 'prepare-merged-sources
                      (lambda _
                        (for-each
                          (lambda (d)
                            (copy-recursively d "merged-src"
                              #:copy-file (lambda (source target)
                                            (if (file-exists? target)
                                              (begin
                                                (write (string-append "Concatenating " source " into " target))
                                                (let ((targetPort (open-file target "a")))
                                                  (newline targetPort)
                                                  (call-with-input-file source
                                                    (lambda (sourcePort)
                                                      (let loop ((char (read-char sourcePort)))
                                                        (if (not (eof-object? char))
                                                          (begin
                                                            (display char targetPort)
                                                            (loop (read-char sourcePort)))))))
                                                  (close targetPort))
                                                  #t)
                                              (copy-file source target)))))
                          (list
                            "subprojects/base-services"
                            "subprojects/base-services-groovy"
                            "subprojects/build-cache"
                            "subprojects/build-option"
                            "subprojects/cli"
                            "subprojects/core"
                            "subprojects/composite-builds"
                            "subprojects/core-api"
                            "subprojects/core-impl"
                            "subprojects/dependency-management"
                            "subprojects/diagnostics"
                            "subprojects/ivy"
                            "subprojects/javascript"
                            "subprojects/jvm-services"
                            "subprojects/language-groovy"
                            "subprojects/language-java"
                            "subprojects/language-jvm"
                            "subprojects/launcher"
                            "subprojects/logging"
                            "subprojects/maven"
                            "subprojects/messaging"
                            "subprojects/model-core"
                            "subprojects/model-groovy"
                            "subprojects/native"
                            "subprojects/persistent-cache"
                            "subprojects/platform-base"
                            "subprojects/platform-jvm"
                            "subprojects/plugin-development"
                            "subprojects/plugin-use"
                            "subprojects/plugins"
                            "subprojects/process-services"
                            "subprojects/publish"
                            "subprojects/reporting"
                            "subprojects/resources"
                            "subprojects/resources-http"
                            "subprojects/testing-base"
                            "subprojects/testing-junit-platform"
                            "subprojects/testing-jvm"
                            "subprojects/tooling-api"
                            "subprojects/version-control"
                            "subprojects/workers"))))
                    (add-after 'prepare-merged-sources 'unshade-imports
                      (lambda _ ; TODO: SHARED_PACKAGES in DaemonGroovyCompiler should contain both shaded and unshaded package names
                        (substitute* (find-files "merged-src" ".*\\.(java|groovy)$")
                          (("groovyjarjarasm") "org.objectweb") ; no dot at the end of the pattern as otherwise it would miss some package mentions
                          (("groovyjarjarantlr") "antlr")
                          (("org\\.gradle\\.mvn3.") ""))))
                    (add-after 'prepare-merged-sources 'patch-jcip
                      (lambda _
                        (substitute* (find-files "merged-src" ".*\\.(java|groovy)$")
                          (("import net\\.jcip\\.annotations\\.((Not)?ThreadSafe;)" _ name)
                            (string-append "import javax.annotation.concurrent." name)))))
                    (add-after 'prepare-merged-sources 'patch-for-newer-guava
                      (lambda _
                        (substitute* (find-files "merged-src" ".*\\.(java|groovy)$")
                          (("import static com.google.common.collect.Iterators.emptyIterator;")
                            "import static java.util.Collections.emptyIterator;")
                          (("CharMatcher.JAVA_ISO_CONTROL") "CharMatcher.javaIsoControl()")
                          (("Iterators.emptyIterator\\(\\)") "java.util.Collections.emptyIterator()")
                          (("Objects.toStringHelper") "com.google.common.base.MoreObjects.toStringHelper"))))
                    (add-before 'build 'patch-build.xml
                      (lambda _
                        (substitute* "build.xml"
                          (("<javac ([^>]+)>" all args) (string-append
                                                          "<taskdef name=\"groovyc\" classname=\"org.codehaus.groovy.ant.Groovyc\" classpathref=\"classpath\"/>"
                                                          "<groovyc " args " fork=\"true\"><classpath refid=\"classpath\"/>"
                                                          "<javac debug=\"true\" " args ">"))
                          (("</javac>" all) (string-append all "</groovyc>")))))
                    (add-before 'build 'remove-dependencies
                      (lambda _
                        ; Gradle only depends on javascript-base plugin, everything else can be removed
                        (delete-file-recursively "merged-src/src/main/java/org/gradle/plugins/javascript/coffeescript")
                        (delete-file-recursively "merged-src/src/main/java/org/gradle/plugins/javascript/envjs")
                        (delete-file-recursively "merged-src/src/main/java/org/gradle/plugins/javascript/jshint")
                        (delete-file-recursively "merged-src/src/main/java/org/gradle/plugins/javascript/rhino")

                        (for-each delete-file
                          (list
                            ; Only used in Tooling API and tests
                            "merged-src/src/main/java/org/gradle/tooling/internal/consumer/ConnectorServices.java"
                            "merged-src/src/main/java/org/gradle/tooling/internal/consumer/DistributionFactory.java"
                            "merged-src/src/main/java/org/gradle/tooling/internal/consumer/DistributionInstaller.java"
                            "merged-src/src/main/java/org/gradle/tooling/internal/consumer/DefaultGradleConnector.java"
                            "merged-src/src/main/java/org/gradle/tooling/GradleConnector.java"
                            ))))
                    (add-before 'build 'copy-resources
                      (lambda _
                        (copy-recursively "merged-src/src/main/resources" "build/classes")))
                    (add-before 'build 'generate-build-receipt
                      (lambda _
                        (mkdir-p "build/classes/org/gradle")
                        (with-output-to-file "build/classes/org/gradle/build-receipt.properties"
                          (lambda _
                            (display
                              (string-append
                                "commitId=0000000000000000000000000000000000000000\n"
                                "buildTimestampIso=unknown\n"
                                "versionNumber=" ,version "-bootstrap-0\n"))))))
                    (add-before 'build 'generate-imports-and-mappings
                      (lambda _
                        (use-modules (ice-9 regex) (ice-9 string-fun) (srfi srfi-1))
                        (let* ((is-normal-source? (lambda (file stat)
                                                    (and
                                                      ((file-name-predicate "\\.(groovy|java)$") file stat)
                                                      (not (string-contains file "/package-info.java")))))
                                (get-package-sources-exactly-in
                                  (lambda (package-path) (find-files package-path
                                                           (lambda (file stat)
                                                             (and
                                                               ; equal is also ok as that is the '/' character added to the package-path
                                                               (<= (string-rindex file #\/) (string-length package-path))
                                                               (is-normal-source? file stat))))))
                                (get-package-sources-recursively-in
                                  (lambda (package-path) (find-files package-path is-normal-source?)))
                                (get-simple-name
                                  (lambda (path)
                                    (let* ((name-with-extension (basename path))
                                            (last-dot-index (string-rindex name-with-extension #\.)))
                                      (if last-dot-index
                                        (string-take name-with-extension last-dot-index)
                                        name-with-extension))))
                                (get-full-package-name
                                  (lambda (path)
                                    (string-replace-substring (dirname path) "/" ".")))
                                (api-sources (with-directory-excursion "merged-src/src/main/java"
                                               (filter
                                                 (lambda (path) (not (or
                                                                       (string-contains path "/internal/") ; from ext.publicApiExcludes

                                                                       ; from excludePackage entries in defaultImports task:
                                                                       (string-contains path "org/gradle/tooling/")
                                                                       (string-contains path "org/gradle/testfixtures/")
                                                                       (string-match "org/gradle/plugins/ide/eclipse/model/[^/]+" path)
                                                                       (string-match "org/gradle/plugins/ide/idea/model/[^/]+" path)
                                                                       (string-match "org/gradle/api/tasks/testing/logging/[^/]+" path)
                                                                       (string-match "org/gradle/plugins/binaries/model/[^/]+" path)
                                                                       (string-match "org/gradle/platform/base/test/[^/]+" path))))
                                                 (sort!
                                                   (append ; from ext.publicApiIncludes
                                                     (apply append (map get-package-sources-exactly-in
                                                                     (list "org/gradle"
                                                                           "org/gradle/plugin/repository"
                                                                           "org/gradle/plugin/use"
                                                                           "org/gradle/plugin/management")))
                                                     (apply append (map get-package-sources-recursively-in
                                                                     (list "org/gradle/api"
                                                                           "org/gradle/authentication"
                                                                           "org/gradle/buildinit"
                                                                           "org/gradle/caching"
                                                                           "org/gradle/concurrent"
                                                                           "org/gradle/deployment"
                                                                           "org/gradle/external/javadoc"
                                                                           "org/gradle/ide"
                                                                           "org/gradle/includedbuild"
                                                                           "org/gradle/ivy"
                                                                           "org/gradle/jvm"
                                                                           "org/gradle/language"
                                                                           "org/gradle/maven"
                                                                           "org/gradle/nativeplatform"
                                                                           "org/gradle/normalization"
                                                                           "org/gradle/platform"
                                                                           "org/gradle/play"
                                                                           "org/gradle/plugin/devel"
                                                                           "org/gradle/plugins"
                                                                           "org/gradle/process"
                                                                           "org/gradle/testfixtures"
                                                                           "org/gradle/testing/jacoco"
                                                                           "org/gradle/tooling"
                                                                           "org/gradle/model"
                                                                           "org/gradle/testkit"
                                                                           "org/gradle/testing"
                                                                           "org/gradle/vcs"
                                                                           "org/gradle/workers"))))
                                                   string<?))))
                                (api-mappings
                                  (let ((mapping-table
                                          ; To generate mappings in the same order as Gradle does, resulting alist should be sorted by path.
                                          ; However, assoc-set! adds new entries to the beginning of a list, so reverse the resulting list to
                                          ; restore the path order. Fold-right cannot be used here as it will make individual name-mapping lists
                                          ; in reversed path order.
                                          (reverse (fold
                                                     (lambda (path mapping-table)
                                                       (let* ((name (get-simple-name path))
                                                               (name-mappings (or (assoc-ref mapping-table name) '())))
                                                         (assoc-set! mapping-table
                                                           name
                                                           (append
                                                             name-mappings
                                                             (list (string-append (get-full-package-name path) "." name))))))
                                                     '()
                                                     api-sources))))
                                    (map
                                      (lambda (name-mapping)
                                        (string-append
                                          (car name-mapping) ":"
                                          (string-join (cdr name-mapping) ";")
                                          ";"))
                                      mapping-table)))
                                (default-imports (delete-duplicates (map
                                                                      (lambda (path) (string-append "import " (get-full-package-name path) ".*"))
                                                                      api-sources)))
                                (write-lines-to (lambda (path items)
                                                  (call-with-output-file path
                                                    (lambda (port)
                                                      (for-each
                                                        (lambda (item)
                                                          (display item port)
                                                          (newline port))
                                                        items))))))
                          (write-lines-to "build/classes/api-mapping.txt" api-mappings)
                          (write-lines-to "build/classes/default-imports.txt" default-imports)))))))
    (home-page "https://gradle.org/")
    (synopsis "Open-source build automation tool with an extensible declarative build language")
    (description
      "Gradle Build Tool is a fast, dependable, and adaptable open-source build automation tool with an elegant and extensible declarative build language.
      NOTE: To keep up to date with the current version of Groovy in Guix, this build backports migration to Groovy 3 from Gradle 7.0 and thus partially breaks compatibility with the upstream. To see how it may affect your scripts you can check Groovy-related sections at https://docs.gradle.org/7.0/userguide/upgrading_version_6.html#changes_to_groovy_and_groovy_dsl")
    (license license:asl2.0)))

(define lookup-input
  (module-ref (resolve-module '(guix packages)) 'lookup-input))
(define-syntax-rule (this-package-transitive-native-input name)
  (lookup-input (package-transitive-native-inputs this-package) name))

; TODO: document patches/changes in Gradle docs?
(define gradle-bootstrap-with-gradle
  (package
    (inherit gradle-bootstrap-with-ant)
    (name "gradle")
    (source (origin
              (inherit (package-source gradle-bootstrap-with-ant))
              (patches `(,@common-gradle-patches
                         ))))
    (native-inputs (list
                     ant antlr2 apache-commons-parent-pom-42 groovy-fixed groovy-spock-junit4 groovy-test
                     java-apache-ivy java-aqute-bndlib java-aqute-libg java-byte-buddy-dep java-bouncycastle
                     java-commons-cli java-commons-codec java-commons-collections java-commons-lang
                     java-eclipse-jetty-http java-eclipse-jetty-io java-eclipse-jetty-security java-eclipse-jetty-server
                     java-eclipse-jetty-servlet java-eclipse-jetty-util java-eclipse-jetty-webapp
                     java-fasterxml-jackson-annotations java-equalsverifier-3 java-fasterxml-jackson-core
                     java-fasterxml-jackson-databind java-guice java-gson java-javaee-servletapi java-javaparser java-jaxp
                     java-jcommander-new java-jgit java-jhighlight-codelibs java-jcifs java-jsch
                     java-junit-platform-launcher-5 java-jmock java-jmock-junit4 java-jmock-legacy java-joda-time
                     java-jsoup java-hamcrest-library java-httpcomponents-httpclient java-httpcomponents-httpcore
                     java-mina-core-2 java-mina-sshd-1 java-native-platform-0.14 java-nekohtml
                     java-objenesis java-pegdown java-picocli java-simple-web-4 java-testng
                     java-tunnelvisionlabs-antlr4-runtime java-xmlunit java-xmlunit-legacy
                     js-jquery-tiptip rhino

                     java-jcl-over-slf4j java-log4j-over-slf4j

                     java-plexus-cipher-1.7 java-plexus-container-default-1.7
                     java-plexus-component-annotations-1.7 java-sonatype-oss-parent-pom-5
                     java-sonatype-aether-api-1.13 java-sonatype-aether-impl-1.13 java-sonatype-aether-util-1.13
                     maven-resolver-transport-wagon maven-sonatype-polyglot-common maven-sonatype-polyglot-groovy
                     (fix-maven-3.0 maven-3.0-compat) (fix-maven-3.0 maven-3.0-core) maven-parent-pom-34
                     (fix-maven-3.0 maven-3.0-plugin-api)
                     maven-wagon-file maven-wagon-http maven-wagon-http-shared maven-wagon-provider-api
                       
                     zip))
    (arguments
      `(#:modules ((guix build ant-build-system) (guix build java-utils) (guix build utils) (ice-9 ftw) (srfi srfi-1)
                    (ice-9 string-fun) (srfi srfi-26))
         ,@(substitute-keyword-arguments (package-arguments gradle-bootstrap-with-ant)
             ((#:phases _ '%standard-phases) ; TODO: what to do with gradle-wrapper?
               `(modify-phases %standard-phases
                  ;; TODO: Some of these phases work together with patches - probably they should be source snippets?
                  (add-before 'build 'unshade-imports ; TODO: how to use the same lambda here and in the -bootstrap?
                    (lambda _
                      (substitute* (find-files "." ".*\\.(java|groovy)$")
                        (("groovyjarjarasm") "org.objectweb") ; no dot at the end of the pattern as otherwise it would miss some package mentions
                        (("groovyjarjarantlr") "antlr"))))
                  (add-before 'build 'patch-for-newer-guava
                    (lambda _
                      (substitute* (find-files "." ".*\\.(java|groovy)$")
                        (("import static com.google.common.collect.Iterators.emptyIterator;")
                          "import static java.util.Collections.emptyIterator;")
                        (("CharMatcher.JAVA_ISO_CONTROL") "CharMatcher.javaIsoControl()")
                        (("Iterators.emptyIterator\\(\\)") "java.util.Collections.emptyIterator()")
                        (("ListenableFutureTask") "TrustedListenableFutureTask")
                        (("Objects.toStringHelper") "com.google.common.base.MoreObjects.toStringHelper"))))
                  (add-before 'build 'patch-for-newer-maven
                    (lambda _
                      (substitute* (find-files "." ".*\\.(java|groovy)$")
                        (("org\\.eclipse\\.aether\\.(RepositorySystemSession)" _ name) 
                          (string-append "org.sonatype.aether." name)))))
                  (add-before 'build 'patch-for-newer-spock
                    (lambda _
                      (substitute* (find-files "." ".*\\.(java|groovy)$")
                        (("@RunWith\\(ConsoleAttachmentTestRunner(\\.class)?\\)") "@WithAttachedConsole")
                        (("@RunWith\\(FluidDependenciesResolveRunner(\\.class)?\\)") "@FluidDependenciesResolveTest")
                        (("@RunWith\\(GradleMetadataResolveRunner(\\.class)?\\)") "@GradleMetadataResolveTest")
                        (("(org\\.gradle\\.integtests\\.fixtures\\.)?GradleMetadataResolveRunner")
                          "org.gradle.integtests.fixtures.extensions.GradleMetadataResolveInterceptor")
                        (("(extends[[:space:]]+)?(org\\.spockframework\\.runtime\\.extension\\.)?AbstractAnnotationDrivenExtension"
                           _ import-prefix package-prefix)
                          (string-append
                            (if import-prefix "implements " "")
                            (or package-prefix "")
                            "IAnnotationDrivenExtension"))
                        (("@RunWith\\(MultiVersionSpecRunner(\\.class)?\\)") "@MultiVersionTest")
                        (("@RunWith\\(Runner(\\.class)?\\)") "@GradleRunnerTest")
                        (("@RunWith\\(ToolingApiCompatibilitySuiteRunner(\\.class)?\\)") "@ToolingApiTest"))))
                  (add-before 'build 'patch-jcip
                    (lambda _
                      (substitute* (find-files "." ".*\\.(java|groovy)$")
                        (("import net\\.jcip\\.annotations\\.((Not)?ThreadSafe;)" _ name)
                          (string-append "import javax.annotation.concurrent." name)))))
                  (add-before 'build 'patch-poms-for-https
                    (lambda _
                      (substitute* (find-files "." ".*\\.(groovy|pom|xml)$")
                        (("http://maven.apache.org/xsd/maven-4.0.0.xsd")
                          "https://maven.apache.org/xsd/maven-4.0.0.xsd"))))
                  ;; Remove online dependencies, dependency loops and other too complex dependencies
                  (add-before 'build 'remove-complex-dependencies
                    (lambda _
                      (for-each delete-file
                        (list
                          "buildSrc/src/main/groovy/org/gradle/build/docs/CacheableAsciidoctorTask.groovy" ; depends on JRuby which is not packaged in Guix
                          "buildSrc/src/main/groovy/org/gradle/testing/DistributedPerformanceTest.groovy" ; depends on a remote CI system
                          "buildSrc/src/main/groovy/org/gradle/testing/PerformanceTest.java" ; depends on previous versions of Gradle
                          "subprojects/ide/src/main/java/org/gradle/plugins/ide/idea/internal/IdeaScalaConfigurer.java" ; depends on Scala

                          ;; Depend on dd-plist library and only required for a proprietary IDE:
                          "subprojects/ide-native/src/main/java/org/gradle/api/internal/PropertyListTransformer.java"
                          "subprojects/ide-native/src/main/java/org/gradle/plugins/ide/api/PropertyListGeneratorTask.java"
                          "subprojects/ide-native/src/main/java/org/gradle/plugins/ide/internal/generator/PropertyListPersistableConfigurationObject.java"

                          ;; Depend on Netty:
                          "subprojects/internal-integ-testing/src/main/groovy/org/gradle/test/fixtures/server/http/TestProxyServer.groovy"
                          "subprojects/core/src/integTest/groovy/org/gradle/api/HttpProxyScriptPluginIntegrationSpec.groovy"
                          "subprojects/dependency-management/src/integTest/groovy/org/gradle/integtests/resolve/http/AbstractProxyResolveIntegrationTest.groovy"
                          "subprojects/dependency-management/src/integTest/groovy/org/gradle/integtests/resolve/http/HttpProxyResolveIntegrationTest.groovy"
                          "subprojects/dependency-management/src/integTest/groovy/org/gradle/integtests/resolve/http/HttpsProxyResolveIntegrationTest.groovy"
                          "subprojects/resources-s3/src/integTest/groovy/org/gradle/integtests/resource/s3/maven/MavenS3ProxiedRepoIntegrationTest.groovy"
                          "subprojects/wrapper/src/integTest/groovy/org/gradle/integtests/WrapperHttpIntegrationTest.groovy"

                          ;; Pass with TestNG 6.3.1 but fail with TestNG 6.14.3 (the version included in Guix):
                          ;; (TODO: try re-enabling once TestNG is updated in Guix)
                          "subprojects/testing-jvm/src/test/groovy/org/gradle/api/internal/tasks/testing/testng/TestNGTestClassProcessorTest.groovy"
                          ))
                      ;;depend on previous versions of Gradle
                      (delete-file-recursively "buildSrc/src/main/groovy/org/gradle/binarycompatibility")
                      (delete-file-recursively "buildSrc/src/test/groovy/org/gradle/binarycompatibility")
                      (delete-file-recursively "buildSrc/src/main/groovy/org/gradle/testing/performance")
                      (delete-file-recursively "buildSrc/src/test/groovy/org/gradle/testing/performance")

                      ; Depend on dd-plist library and only required for a properietary IDE:
                      (delete-file-recursively "subprojects/ide-native/src/main/java/org/gradle/ide/xcode")
                      (delete-file-recursively "subprojects/ide-native/src/test/groovy/org/gradle/ide/xcode")
                      (delete-file-recursively "subprojects/ide-native/src/testFixtures/groovy/org/gradle/ide/xcode")

                      (substitute* (find-files "." "\\.gradle$")
                        ((" crossVersionTest[A-Za-z]+ " all) (string-append "// " all)) ; dependencies for tests depending on previous versions of Gradle
                        )))
                  (add-before 'build 'generate-groovy-pom ; TODO: move this to groovy package
                    (generate-pom.xml "groovy-pom.xml" "org.codehaus.groovy" "groovy" ,(package-version groovy-fixed)
                      #:dependencies '(
                                        ; These packages are shaded into Groovy in the upstream:
                                        ("antlr" "antlr" ,(package-version antlr2))
                                        ("com.tunnelvisionlabs" "antlr4-runtime" ,(package-version java-tunnelvisionlabs-antlr4-runtime))
                                        ("org.ow2.asm" "asm" ,(package-version java-asm-9))
                                        ("org.ow2.asm" "asm-commons" ,(package-version java-asm-commons-9))
                                        ("org.ow2.asm" "asm-tree" ,(package-version java-asm-tree-9))
                                        ("org.ow2.asm" "asm-util" ,(package-version java-asm-util-9))
                                        ("org.codehaus.groovy" "parser-antlr4" ,(package-version groovy-fixed))
                                        ("info.picocli" "picocli" ,(package-version java-picocli))
                                        ; These are optional runtime dependencies in the upstream:
                                        ;("com.thoughtworks.xstream" "xstream" "$xstreamVersion")
                                        ;("org.fusesource.jansi" "jansi" "$jansiVersion")
                                        ;("org.apache.ivy" "ivy" "$ivyVersion")
                                        ;("org.codehaus.gpars" "gpars" "$gparsVersion")
                                        )))
                  (add-before 'build 'generate-groovy-groovydoc-pom ; TODO: move this to groovy package
                    (generate-pom.xml "groovy-groovydoc-pom.xml" "org.codehaus.groovy" "groovy-groovydoc"
                      ,(package-version groovy-fixed)
                      #:dependencies '(("org.codehaus.groovy" "groovy" ,(package-version groovy-fixed))
                                       ("org.codehaus.groovy" "groovy-docgenerator" ,(package-version groovy-fixed))
                                       ("org.codehaus.groovy" "groovy-templates" ,(package-version groovy-fixed))
                                       ("com.github.javaparser" "javaparser-core" ,(package-version java-javaparser))
                                       ("antlr" "antlr" ,(package-version antlr2)))))
                  (add-before 'build 'generate-groovy-parser-antlr4-pom ; TODO: move this to groovy package
                    (generate-pom.xml "parser-antlr4-pom.xml" "org.codehaus.groovy" "parser-antlr4"
                      ,(package-version groovy-fixed)
                      #:dependencies '(("com.tunnelvisionlabs" "antlr4-runtime"
                                         ,(package-version java-tunnelvisionlabs-antlr4-runtime)))))
                  (add-before 'build 'patch-asm-version
                    (lambda _
                      (substitute* "gradle/dependencies.gradle"
                        ;'*' (and not '+') in '[...]*:' is to include 'asm' module in addition to modules with suffixes:
                        (("(org.ow2.asm:asm[^'\":]*:)([0-9]+[0-9.]*)([:'@\"])" _ prefix version suffix)
                          (string-append prefix ,(package-version java-asm-9) suffix)))))
                  (add-before 'build 'force-local-groovy
                    (lambda _
                      (substitute* (filter
                                     (lambda (path) (not (string-suffix? "gradle/dependencies.gradle" path)))
                                     (find-files "." ".*\\.gradle.*"))
                        (("libraries.(javaParser|groovy[[:alpha:]]*)") "localGroovy()")
                        (("libraries.spock" all) (string-append "localGroovy()," all)))))
                  (add-before 'build 'patch-versions
                    (lambda _ ; TODO: implement it in init.gradle instead
                      (substitute* "gradle/dependencies.gradle"
                        (("(com.google.guava:)guava-jdk5:([0-9][0-9.]+)(@jar)?([:'\"])" _ prefix version _ suffix)
                          (string-append prefix "guava:[" version ",)" suffix))
                        (((string-append "((com.google.code.findbugs:jsr305"
                           "|nl.jqno.equalsverifier:equalsverifier"
                           "|org.apache.maven.wagon:wagon-[^'\":]+"
                           "|org.apache.xbean:xbean-[^'\":]+"
                           "|org.eclipse.jetty:jetty-server"
                           "|org.objenesis:objenesis"
                           "):)([0-9]+[0-9.]*)([:'@\"])") _ prefix _ version suffix)
                          (string-append prefix "[" version ",)" suffix))
                        (("net.jcip:jcip-annotations:([0-9][0-9.]+)([:'@\"])" _ _ suffix)
                          (string-append "com.google.code.findbugs:jsr305:[3,)" suffix))
                        (("(org.fusesource.jansi:jansi:)([0-9][0-9.]+)([:'@\"])" _ prefix _ suffix)
                          (string-append prefix "[1.16,2)" suffix))
                        (("([:'\"])([0-9]+)([0-9Ma-z.-]*)([:'@\"])" _ prefix major-version rest-version suffix)
                          (string-append prefix "["
                            major-version rest-version ", "
                            (number->string (1+ (string->number major-version))) ")"
                            suffix)))

                      (substitute* '("buildSrc/build.gradle"
                                      "subprojects/docs/docs.gradle"
                                      "subprojects/docs/src/transforms/release-notes.gradle"
                                      "subprojects/javascript/javascript.gradle"
                                      "subprojects/maven/maven.gradle"
                                      "subprojects/reporting/reporting.gradle"
                                      "subprojects/testing-jvm/testing-jvm.gradle")
                        (("(com.google.guava:)guava-jdk5:([0-9][0-9.]+)(@jar)?([:'\"])" _ prefix version _ suffix)
                          (string-append prefix "guava:[" version ",)" suffix))
                        (((string-append "((org.ow2.asm:asm[^'\":]*" ; '*' is intentional to include 'asm' module
                            "|com.google.code.findbugs:jsr305"
                            "|com.google.inject:guice"
                            "|org.objenesis:objenesis"
                            "):)([0-9]+[0-9.]*)([:'@\"])") _ prefix _ version suffix)
                          (string-append prefix "[" version ",)" suffix))
                        (("net.jcip:jcip-annotations:([0-9][0-9.]+)([:'@\"])" _ _ suffix)
                          (string-append "com.google.code.findbugs:jsr305:[3,)" suffix))
                        (("(:)([0-9]+)([0-9.MRa-z-]*)([:'@\"])" _ prefix major-version rest-version suffix)
                          (string-append prefix "["
                            major-version rest-version ", "
                            (number->string (1+ (string->number major-version))) ")"
                            suffix)))))

                  ;; This phase ensures any .gradle.kts not in the dekotlinize patch fails the build
                  (add-before 'build 'rename-kts-build-files
                    (lambda _
                      (for-each
                        (lambda (f)
                          (rename-file
                            f
                            (string-drop-right f 4)))
                        (find-files "." ".*\\.gradle\\.kts"))))
                  (add-before 'build 'prepare-build-environment
                    (lambda* (#:key inputs outputs #:allow-other-keys)
                      (let* ((dir (string-append (getenv "TMP") "/build-home"))
                             (local-libs-dir (string-append dir "/local-libs"))
                             (repository-dir (string-append dir "/.m2/repository"))
                             (roots (map cdr inputs))
                             (m2-packages (filter
                                            (lambda (input)
                                              (file-exists? (string-append input "/lib/m2")))
                                            roots))
                             (m2-roots (map
                                         (lambda (input) (string-append input "/lib/m2"))
                                         m2-packages)))
                        (mkdir-p repository-dir)
                        (for-each
                          (lambda (m2-root)
                            (with-directory-excursion m2-root
                              (for-each
                                (lambda (path-with-dot)
                                  (let* ((path-relative-to-m2-root (substring path-with-dot 2))
                                         (target-path (string-append m2-root "/" path-relative-to-m2-root))
                                         (link-itself (string-append repository-dir "/" path-relative-to-m2-root)))
                                    (mkdir-p (dirname link-itself))
                                    (if (file-exists? link-itself)
                                      (invoke "cmp" "-l" target-path link-itself)
                                      (symlink target-path link-itself))))
                                (find-files "." ".+"))))
                          m2-roots)

                        (use-modules (ice-9 regex)) ; for string-match
                        (let* (
                                (mavenize-package (lambda* (pkg version group name source-path #:optional attribute)
                                                    (let* ((source-extension-with-dot (string-drop
                                                                                        source-path
                                                                                        (string-rindex source-path #\.)))
                                                            (groupPath (string-replace-substring group "." "/"))
                                                            (path
                                                              (string-append
                                                                repository-dir "/"
                                                                groupPath "/" name "/" version "/"
                                                                name "-" version
                                                                (if attribute
                                                                  (string-append "-" attribute)
                                                                  "")
                                                                source-extension-with-dot)))
                                                      (mkdir-p (dirname path))
                                                      (symlink (string-append pkg source-path) path)
                                                      path)))
                                (fix-grafted-jar (lambda (out-jar)
                                  (let* ((unzip-command (string-append ,unzip "/bin/unzip"))
                                          (zip-command (string-append ,zip "/bin/zip")))
                                    (with-directory-excursion (mkdtemp "jar-contents.XXXXXX")
                                      ; This command is expected to return a non-zero code but still extract all files
                                      (system* unzip-command out-jar)
                                      (delete-file out-jar)
                                      (let* ((files (find-files "." ".*" #:directories? #t))
                                              (command `(,zip-command "-0" "-X" ,out-jar ,@files)))
                                        (apply invoke command))))))

                                (antlrMavenPath
                                  (mavenize-package ,(this-package-transitive-native-input "antlr2")
                                    ,(package-version (this-package-transitive-native-input "antlr2"))
                                    "antlr" "antlr" "/lib/antlr.jar"))
                                (antlr4RuntimeMavenPath 
                                  (mavenize-package
                                    ,(this-package-transitive-native-input "java-tunnelvisionlabs-antlr4-runtime")
                                    ,(package-version (this-package-transitive-native-input
                                                        "java-tunnelvisionlabs-antlr4-runtime"))
                                  "com.tunnelvisionlabs" "antlr4-runtime" "/share/java/java-antlr4-runtime.jar"))
                                (asmMavenPath
                                  (mavenize-package ,java-asm-9 ,(package-version java-asm-9)
                                    "org.ow2.asm" "asm" "/share/java/asm9.jar"))
                                (asmAnalysisMavenPath
                                  (mavenize-package ,java-asm-analysis-9 ,(package-version java-asm-analysis-9)
                                    "org.ow2.asm" "asm-analysis" "/share/java/asm-analysis.jar"))
                                (asmCommonsMavenPath
                                  (mavenize-package ,java-asm-commons-9 ,(package-version java-asm-commons-9)
                                    "org.ow2.asm" "asm-commons" "/share/java/asm-commons8.jar"))
                                (asmTreeMavenPath
                                  (mavenize-package ,java-asm-tree-9 ,(package-version java-asm-tree-9)
                                    "org.ow2.asm" "asm-tree" "/share/java/asm-tree.jar"))
                                (asmUtilMavenPath
                                  (mavenize-package ,java-asm-util-9 ,(package-version java-asm-util-9)
                                    "org.ow2.asm" "asm-util" "/share/java/asm-util8.jar"))
                                (javaParserMavenPath
                                  (mavenize-package ,(this-package-transitive-native-input "java-javaparser")
                                    ,(package-version (this-package-transitive-native-input "java-javaparser"))
                                    "com.github.javaparser" "javaparser-core" "/share/java/javaparser-core.jar"))
                                (picocliMavenPath
                                  (mavenize-package ,(this-package-transitive-native-input "java-picocli")
                                    ,(package-version (this-package-transitive-native-input "java-picocli"))
                                                    "info.picocli" "picocli" "/share/java/picocli.jar"))

                                (classpathWithoutAntlrAsmGroovyMina
                                  (string-join
                                    (filter
                                      (lambda (path) (and
                                                       (not (string-match ".*[^[:alpha:]]asm[^[:alpha:]].*" path))
                                                       (not (string-match ".*/antlr\\.jar$" path))
                                                       (not (string-match ".*(mina|sshd).*\\.jar$" path)) ; breaks Java NIO if not excluded
                                                       (not (string-match ; not a jar from a groovy package in the store
                                                              ".*/[[:alnum:]]{32}-groovy-[0-9.]+/.*\\.jar$" path))))
                                      (string-split (getenv "CLASSPATH") #\:))
                                    ":")))

                          (substitute* (find-files
                                         (string-append dir "/.m2/repository/com/google/guava")
                                         "\\.pom$")
                            ((">[[:digit:].]+-android<") (string-append ">" ,(package-version java-guava) "-jre<")))

                          ; TODO: fix the packages instead?
                          (mavenize-package ,(this-package-transitive-native-input "java-cglib") ,(package-version (this-package-transitive-native-input "java-cglib"))
                            "cglib" "cglib"
                            "/share/java/cglib.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-aqute-bndlib") ,(package-version (this-package-transitive-native-input "java-aqute-bndlib"))
                            "biz.aQute.bnd" "biz.aQute.bndlib" "/share/java/java-bndlib.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-aqute-libg") ,(package-version (this-package-transitive-native-input "java-aqute-libg"))
                            "biz.aQute.bnd" "biz.aQute.bndlib.libg" "/share/java/java-aqute-libg.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-jcommander") ,(package-version (this-package-transitive-native-input "java-jcommander"))
                            "com.beust" "jcommander" "/share/java/java-jcommander.jar")
                          (mavenize-package ,(this-package-transitive-native-input "js-jquery-tiptip") ,(package-version (this-package-transitive-native-input "js-jquery-tiptip"))
                            "com.drewwilson.code" "jquery.tipTip" "/share/javascript/js-jquery-tiptip/jquery.tipTip.minified.js" "minified")
                          (mavenize-package ,(this-package-transitive-native-input "java-gson") ,(package-version (this-package-transitive-native-input "java-gson"))
                            "com.google.code.gson" "gson" "/share/java/gson.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-fasterxml-jackson-annotations") ,(package-version (this-package-transitive-native-input "java-fasterxml-jackson-annotations"))
                            "com.fasterxml.jackson.core" "jackson-annotations" "/share/java/jackson-annotations.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-fasterxml-jackson-core") ,(package-version (this-package-transitive-native-input "java-fasterxml-jackson-core"))
                            "com.fasterxml.jackson.core" "jackson-core" "/share/java/jackson-core.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-fasterxml-jackson-databind") ,(package-version (this-package-transitive-native-input "java-fasterxml-jackson-databind"))
                            "com.fasterxml.jackson.core" "jackson-databind" "/share/java/jackson-databind.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-jsch") ,(package-version (this-package-transitive-native-input "java-jsch"))
                            "com.jcraft" "jsch" (string-append "/share/java/jsch-" ,(package-version java-jsch) ".jar"))
                          (mavenize-package ,(this-package-transitive-native-input "java-commons-collections") ,(package-version (this-package-transitive-native-input "java-commons-collections"))
                            "commons-collections" "commons-collections"
                            (string-append "/share/java/commons-collections-" ,(package-version java-commons-collections) ".jar"))
                          (mavenize-package ,(this-package-transitive-native-input "java-commons-lang") ,(package-version (this-package-transitive-native-input "java-commons-lang"))
                            "commons-lang" "commons-lang"
                            (string-append "/share/java/commons-lang-" ,(package-version java-commons-lang) ".jar"))
                          (mavenize-package ,(this-package-transitive-native-input "java-javaee-servletapi") ,(package-version (this-package-transitive-native-input "java-javaee-servletapi"))
                            "javax.servlet" "javax.servlet-api" "/share/java/javax-servletapi.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-joda-time") ,(package-version (this-package-transitive-native-input "java-joda-time"))
                            "joda-time" "joda-time" "/share/java/java-joda-time.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-byte-buddy-dep") ,(package-version (this-package-transitive-native-input "java-byte-buddy-dep"))
                            "net.bytebuddy" "byte-buddy-dep" "/share/java/byte-buddy-dep.jar")
                          (mavenize-package ,(this-package-transitive-native-input "ant") ,(package-version (this-package-transitive-native-input "ant"))
                            "org.apache.ant" "ant" "/lib/ant.jar")
                          (mavenize-package ,(this-package-transitive-native-input "ant") ,(package-version (this-package-transitive-native-input "ant"))
                            "org.apache.ant" "ant-launcher" "/lib/ant-launcher.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-httpcomponents-httpclient") ,(package-version (this-package-transitive-native-input "java-httpcomponents-httpclient"))
                            "org.apache.httpcomponents" "httpclient" "/share/java/httpcomponents-httpclient.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-httpcomponents-httpcore") ,(package-version (this-package-transitive-native-input "java-httpcomponents-httpcore"))
                            "org.apache.httpcomponents" "httpcore" "/share/java/httpcomponents-httpcore.jar")

                          (fix-grafted-jar (mavenize-package ,(this-package-transitive-native-input "java-apache-ivy") ,(package-version (this-package-transitive-native-input "java-apache-ivy"))
                                     "org.apache.ivy" "ivy" "/share/java/ivy.jar"))

                          (mavenize-package ,(this-package-transitive-native-input "maven-resolver-transport-wagon") ,(package-version (this-package-transitive-native-input "maven-resolver-transport-wagon"))
                            "org.apache.maven.resolver" "maven-resolver-transport-wagon" "/share/java/maven-resolver-transport-wagon.jar")
                          (mavenize-package ,(this-package-transitive-native-input "maven-wagon-file") ,(package-version (this-package-transitive-native-input "maven-wagon-file"))
                            "org.apache.maven.wagon" "wagon-file" "/share/java/maven-wagon-file.jar")
                          (mavenize-package ,(this-package-transitive-native-input "maven-wagon-http") ,(package-version (this-package-transitive-native-input "maven-wagon-http"))
                            "org.apache.maven.wagon" "wagon-http" "/share/java/maven-wagon-http.jar")
                          (mavenize-package ,(this-package-transitive-native-input "maven-wagon-http-shared") ,(package-version (this-package-transitive-native-input "maven-wagon-http-shared"))
                            "org.apache.maven.wagon" "wagon-http-shared" "/share/java/maven-wagon-http-shared.jar")

                          (for-each
                            (lambda (prefix)
                              (mavenize-package ,(this-package-transitive-native-input "java-bouncycastle") ,(package-version (this-package-transitive-native-input "java-bouncycastle"))
                                "org.bouncycastle" prefix
                                (string-append "/share/java/" prefix "-"
                                  (string-concatenate (string-split ,(package-version java-bouncycastle) #\.)) ".jar")))
                            (list "bcpg-jdk15on" "bcprov-jdk15on"))

                          (let ((groovyLocalMavenPath (mavenize-package ,groovy-fixed ,(package-version groovy-fixed)
                                                  "org.codehaus.groovy" "groovy" "/lib/groovy.jar")))
                            (rename-file
                              "groovy-pom.xml"
                              (string-append (string-drop-right groovyLocalMavenPath 4) ".pom")))
                          (for-each
                            (lambda (module)
                              (let
                                ((generatedPomFile (string-append module "-pom.xml"))
                                 (localMavenPath (mavenize-package ,(this-package-transitive-native-input "groovy")
                                                   ,(package-version (this-package-transitive-native-input "groovy"))
                                                   "org.codehaus.groovy"
                                                   (string-append module)
                                                   (string-append "/lib/" module ".jar"))))
                                (when (file-exists? generatedPomFile)
                                  (rename-file
                                    generatedPomFile
                                    (string-append (string-drop-right localMavenPath 4) ".pom")))))
                            (list "groovy-ant" "groovy-datetime" "groovy-dateutil" "groovy-docgenerator"
                                  "groovy-groovydoc" "groovy-json" "groovy-templates" "groovy-xml"
                                  "parser-antlr4"))
                          (mavenize-package ,(this-package-transitive-native-input "groovy-test") ,(package-version (this-package-transitive-native-input "groovy-test"))
                            "org.codehaus.groovy" "groovy-test" "/share/java/groovy-test.jar")

                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-http")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-http"))
                            "org.eclipse.jetty" "jetty-http" "/share/java/eclipse-jetty-http.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-io")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-io"))
                            "org.eclipse.jetty" "jetty-io" "/share/java/eclipse-jetty-io.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-security")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-security"))
                            "org.eclipse.jetty" "jetty-security" "/share/java/eclipse-jetty-security.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-server")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-server"))
                            "org.eclipse.jetty" "jetty-server" "/share/java/eclipse-jetty-server.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-servlet")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-servlet"))
                            "org.eclipse.jetty" "jetty-servlet" "/share/java/eclipse-jetty-servlet.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-util")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-util"))
                            "org.eclipse.jetty" "jetty-util" "/share/java/eclipse-jetty-util.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-eclipse-jetty-webapp")
                            ,(package-version (this-package-transitive-native-input "java-eclipse-jetty-webapp"))
                            "org.eclipse.jetty" "jetty-webapp" "/share/java/eclipse-jetty-webapp.jar")

                          (mavenize-package ,(this-package-transitive-native-input "java-jgit") ,(package-version (this-package-transitive-native-input "java-jgit"))
                            "org.eclipse.jgit" "org.eclipse.jgit" "/share/java/jgit.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-jmock") ,(package-version (this-package-transitive-native-input "java-jmock"))
                            "org.jmock" "jmock" "/share/java/java-jmock.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-jmock-junit4") ,(package-version (this-package-transitive-native-input "java-jmock-junit4"))
                            "org.jmock" "jmock-junit4" "/share/java/java-jmock-junit4.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-jmock-legacy") ,(package-version (this-package-transitive-native-input "java-jmock-legacy"))
                            "org.jmock" "jmock-legacy" "/share/java/java-jmock-legacy.jar")

                          (mavenize-package ,(this-package-transitive-native-input "java-jsoup") ,(package-version (this-package-transitive-native-input "java-jsoup"))
                            "org.jsoup" "jsoup" "/share/java/jsoup.jar")

                          (fix-grafted-jar (mavenize-package ,(this-package-transitive-native-input "rhino") ,(package-version (this-package-transitive-native-input "rhino"))
                            "org.mozilla" "rhino" "/share/java/js.jar"))
                          (mavenize-package ,(this-package-transitive-native-input "java-objenesis") ,(package-version (this-package-transitive-native-input "java-objenesis"))
                            "org.objenesis" "objenesis" "/share/java/objenesis.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-testng") ,(package-version (this-package-transitive-native-input "java-testng"))
                            "org.testng" "testng" "/share/java/java-testng.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-snakeyaml") ,(package-version (this-package-transitive-native-input "java-snakeyaml"))
                            "org.yaml" "snakeyaml" "/share/java/java-snakeyaml.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-jaxp") ,(package-version (this-package-transitive-native-input "java-jaxp"))
                            "xml-apis" "xml-apis" "/share/java/jaxp.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-xerces") ,(package-version (this-package-transitive-native-input "java-xerces"))
                            "xerces" "xercesImpl" "/share/java/xercesImpl.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-xmlunit") ,(package-version (this-package-transitive-native-input "java-xmlunit"))
                            "xmlunit" "xmlunit" "/share/java/java-xmlunit.jar")
                          (mavenize-package ,(this-package-transitive-native-input "java-xmlunit-legacy") ,(package-version (this-package-transitive-native-input "java-xmlunit-legacy"))
                            "xmlunit" "xmlunit-legacy" "/share/java/java-xmlunit-legacy.jar")

                          (mavenize-package ,r-jquerylib "1.12.4" ; TODO: replace with a new js-jquery package
                            "jquery" "jquery.min" "/site-library/jquerylib/lib/1.12.4/jquery-1.12.4.min.js")

                          ; TODO: fix java-guava package instead and/or add a separate package for this
                          (with-directory-excursion dir
                            (mkdir-p "empty-dir")
                            (with-directory-excursion "empty-dir"
                              (invoke "zip" "-r"
                                (string-append
                                  dir
                                  "/.m2/repository/com/google/guava/listenablefuture/9999.0-empty-to-avoid-conflict-with-guava/listenablefuture-9999.0-empty-to-avoid-conflict-with-guava.jar")
                                "."
                                "-i" "*")))
                          
                          ; TODO add a separate package for this
                          (let* ((version ,(package-version docbook-xsl))
                                  (name "docbook-xsl")
                                  (groupPath "docbook")
                                  (path
                                    (string-append
                                      dir "/.m2/repository/"
                                      groupPath "/" name "/" version "/"
                                      name "-" version ".zip")))
                            (mkdir-p (dirname path))
                            (with-directory-excursion (string-append ,docbook-xsl "/xml/xsl/docbook-xsl-" version)
                              (invoke "zip" "-0oyR"
                                path
                                "*")))

                          (let* ((version "1.11")
                                  (name "fusesource-pom")
                                  (groupPath "org/fusesource")
                                  (path
                                    (string-append
                                      dir "/.m2/repository/"
                                      groupPath "/" name "/" version "/"
                                      name "-" version ".pom")))
                            (mkdir-p (dirname path))
                            (symlink   ; TODO: fix java-jansi instead
                              ,(origin
                                 (method url-fetch)
                                 (uri "https://github.com/fusesource/mvnplugins/raw/1009400af302fdea72ea234df9360aabe4921eb3/fusesource-pom/pom.xml")
                                 (sha256 (base32 "1vnbj9gc9qgs73lvna9n102m41qk82flc7ccri2sd2j5ssj9r516")))
                              path))

                          (setenv "CLASSPATH"
                            (string-append
                              ;; Only the correct version of ASM must be on the classpath:
                              asmMavenPath ":" asmAnalysisMavenPath ":" asmCommonsMavenPath ":" asmTreeMavenPath
                                ":" asmUtilMavenPath
                              ; Groovy JARs and dependencies should be mavenized, otherwise they will have incorrect
                              ; names in the /lib output directory. Also Groovy version detection only accepts
                              ; Maven-like file names. 
                              ":" antlrMavenPath ":" antlr4RuntimeMavenPath ":" javaParserMavenPath ":" picocliMavenPath
                              ":" (string-join
                                    (find-files (string-append repository-dir "/org/apache/ant") ".*\\.jar")
                                    ":")
                              ":" (string-join
                                    (find-files (string-append repository-dir "/org/codehaus/groovy") ".*\\.jar")
                                    ":")
                              ":" classpathWithoutAntlrAsmGroovyMina
                              ":" ,gradle-bootstrap-with-ant "/share/java/gradle.jar"))
                          (setenv "JDK_JAVA_OPTIONS" (string-append "-Duser.home=" dir))
                          (setenv "HOME" dir)))))
                  (replace 'build
                    (lambda* (#:key outputs #:allow-other-keys)
                      (invoke
                        "java"
                        "-Dorg.gradle.daemon=false"
                        "org.gradle.launcher.Main"
                        "--init-script" "init.gradle"
                        "--no-build-cache"
                        ; TODO: set number of worker threads based on '--cores' Guix argument
                        "install"
                        "-PbuildTimestamp=19700101000000+0000"
                        (string-append "-Pgradle_installPath=" (assoc-ref outputs "out")))))
                  (add-after 'build 'check-lib-names
                    (lambda* (#:key outputs #:allow-other-keys)
                      (let ((wrong-files
                              (filter
                                (lambda (path)
                                  (and
                                    (not (string-match ".*-[[:digit:]].+\\.jar" path))
                                    (not (string-match ".*/java-.*" path))))
                                (find-files (string-append (assoc-ref outputs "out") "/lib") ".+\\.jar"))))
                        (unless (null? wrong-files)
                          (error "lib directory contains files with incorrect names" wrong-files)))))
                  (add-after 'build 'strip-timestamps
                    (lambda* (#:key outputs #:allow-other-keys)
                      ;; copied from strip-jar-timestamps where it was copied from (gnu build install)
                      (for-each (lambda (file)
                                  (let ((s (lstat file)))
                                    (unless (eq? (stat:type s) 'symlink)
                                      (utime file 0 0 0 0))))
                        (find-files (assoc-ref outputs "out") #:directories? #t))))
                  (delete 'install)
                  (delete 'generate-jar-indices)
                  (delete 'reorder-jar-content)
                  (delete 'strip-jar-timestamps))))))))

(define gradle ; TODO: merge this package with gradle-bootstrap-with-gradle
  (package
    (inherit gradle-bootstrap-with-gradle)
    (name "gradle")
    (arguments
      (substitute-keyword-arguments (package-arguments gradle-bootstrap-with-gradle)
        ((#:phases phases '%standard-phases)
         `(modify-phases ,phases
           (replace 'build
                   (lambda* (#:key outputs #:allow-other-keys)
                     (setenv "CLASSPATH" "")

                     (setenv "GRADLE_OPTS" (string-append "-Dorg.gradle.daemon=false"))
                     (setenv "TERM" "xterm") ; Required for NativePlatformConsoleDetectorTest
                     (invoke
                       (string-append ,gradle-bootstrap-with-gradle "/bin/gradle")
                       "--init-script" "init.gradle"
                       ; TODO: set number of worker threads based on '--cores' Guix argument
                       "test"
                       ; TODO "integTest"
                       "install" ; TODO: generate and install docs
                       "-x" ":docs:test" ; depends on Selenium
                       ;; TODO should the timestamp be included in the version reported by Gradle:
                       "-PbuildTimestamp=19700101000000+0000"
                       (string-append "-Pgradle_installPath=" (assoc-ref outputs "out")))

                     ;; For some reason this file gets included the second time under lib/plugins/ in addition to being
                     ;; included under lib/. Thus it breaks 'check-same check if not deleted.
                     (delete-file (string-append (assoc-ref outputs "out")
                                    "/lib/plugins/asm-util-" ,(package-version java-asm-util-9) ".jar"))))
            ;; should be the very last step to account for changes by post-install phases:
            (add-after 'compress-documentation 'check-same 
              (lambda* (#:key outputs version #:allow-other-keys)
                ;; TODO: use some lightweight tool/implement the comparison in guile
                (invoke (string-append ,diffoscope "/bin/diffoscope")
                  "--exclude-directory-metadata" "yes"
                  ,gradle-bootstrap-with-gradle
                  (assoc-ref outputs "out"))))))))))

; TODO: how to avoid JARs being corrupted by grafting?
gradle
