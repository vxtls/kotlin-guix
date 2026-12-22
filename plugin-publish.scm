;; Loaded by kotlin.scm after the Gradle packages.
;; Reconstruction from the published 0.9.1 sources, checked against the
;; 0.9.7 class files. The upstream plugin's license has not been established.

(define (plugin-publish-dependency-source group artifact version hash)
  (origin
    (method url-fetch)
    (uri (string-append "https://repo.maven.apache.org/maven2/" group
                        "/" artifact "/" version "/" artifact "-" version
                        "-sources.jar"))
    (file-name (string-append artifact "-" version "-sources.zip"))
    (sha256 (base32 hash))))

(define gradle-plugin-publish-reconstructed-0.9.7
  (package
    (name "gradle-plugin-publish-reconstructed")
    (version "0.9.7")
    (source
     (local-file "distfile/plugin-publish-plugin-0.9.1-sources.jar"))
    (build-system ant-build-system)
    (native-inputs
     (list
      (list "gradle" gradle-package)
      (list "unzip" unzip)
      (list "zip" zip)
      (list "maven-model" maven-3.0.4-model)
      (list "reconstruction"
            (local-file "patches/plugin-publish-0.9.1-to-0.9.7.patch"))
      (list "relocator" (local-file "plugin-publish/Relocate.java"))
      (list "commons-io"
            (plugin-publish-dependency-source
             "commons-io" "commons-io" "1.4"
             "1n6lyxrhqhi8hyn1d13hf2cfqsw5mna6wnjkb7sglwiyq2bxn1zr"))
      (list "commons-codec"
            (plugin-publish-dependency-source
             "commons-codec" "commons-codec" "1.3"
             "1jjqwszmvdl0jali95vg6wb8afkyyz27p8kgmfdvyvmdaz1ybw4j"))
      (list "gson"
            (plugin-publish-dependency-source
             "com/google/code/gson" "gson" "2.2.4"
             "0p7bg8yzgdzyrvc7gmlgjjwqn2827bf43c3jwq0xm8b323d064pq"))
      (list "signpost-core"
            (plugin-publish-dependency-source
             "oauth/signpost" "signpost-core" "1.2.1.2"
             "178lkh5pbkn34bcqjnwvcbi1v4wkrkqan1qbkz9nhck94wr6xhwx"))))
    (arguments
     `(#:jdk ,icedtea-8
       #:tests? #f
       #:phases
       (modify-phases %standard-phases
         (replace 'unpack
           (lambda* (#:key source #:allow-other-keys)
             (mkdir "source")
             (chdir "source")
             (invoke "unzip" "-q" source)))
         (add-after 'unpack 'reconstruct-source
           (lambda* (#:key inputs #:allow-other-keys)
             (invoke "patch" "-p1" "--input" (assoc-ref inputs "reconstruction"))
             (mkdir "dependencies")
             (for-each
              (lambda (dependency)
                (invoke "unzip" "-q" (assoc-ref inputs dependency)
                        "-d" (string-append "dependencies/" dependency)))
              '("commons-io" "commons-codec" "gson" "signpost-core"))))
         (delete 'configure)
         (replace 'build
           (lambda* (#:key inputs #:allow-other-keys)
             (let* ((gradle-lib (string-append (assoc-ref inputs "gradle") "/lib"))
                    (maven-model
                     (string-append (assoc-ref inputs "maven-model")
                                    "/lib/m2/org/apache/maven/maven-model/3.0.4/"
                                    "maven-model-3.0.4.jar"))
                    (classpath
                     (string-join (cons maven-model (find-files gradle-lib "\\.jar$")) ":"))
                    (asm-classpath
                     (string-join (find-files gradle-lib "^asm(-.*)?\\.jar$") ":")))
               (mkdir-p "dependency-classes")
               (mkdir-p "plugin-classes")
               (apply invoke "javac" "-encoding" "UTF-8" "-source" "1.6" "-target" "1.6"
                      "-d" "dependency-classes" (find-files "dependencies" "\\.java$"))
               (apply invoke "javac" "-encoding" "UTF-8" "-source" "1.6" "-target" "1.6"
                      "-cp" (string-append "dependency-classes:" classpath)
                      "-d" "plugin-classes" (find-files "com" "\\.java$"))
               (copy-file (assoc-ref inputs "relocator") "Relocate.java")
               (invoke "javac" "-cp" asm-classpath "Relocate.java")
               (invoke "java" "-cp" (string-append ".:" asm-classpath)
                       "Relocate" "assembled" "dependency-classes" "plugin-classes")
               (mkdir-p "assembled/META-INF/gradle-plugins")
               (copy-file "META-INF/gradle-plugins/com.gradle.plugin-publish.properties"
                          "assembled/META-INF/gradle-plugins/com.gradle.plugin-publish.properties")
               (for-each
                (lambda (file)
                  (copy-file (string-append "dependencies/commons-io/META-INF/" file)
                             (string-append "assembled/META-INF/" file)))
                '("LICENSE.txt" "NOTICE.txt"))
               (let ((prefix "dependencies/commons-codec/"))
                 (for-each
                  (lambda (file)
                    (let ((target
                           (string-append "assembled/com/gradle/publish/plugin/dep/"
                                          (substring file (string-length prefix)))))
                      (mkdir-p (dirname target))
                      (copy-file file target)))
                  (find-files "dependencies/commons-codec/org" "\\.html$")))
               (call-with-output-file "assembled/VERSION.txt"
                 (lambda (port) (display "1.0.0\n" port)))
               (call-with-output-file "assembled/META-INF/MANIFEST.MF"
                 (lambda (port)
                   (display "Manifest-Version: 1.0\nClass-Path: maven-model-3.0.4.jar\n\n" port)))
               (with-directory-excursion "assembled"
                 (let ((manifest "META-INF/MANIFEST.MF"))
                   (setenv "TZ" "UTC")
                   (for-each (lambda (file) (utime file 0 0))
                             (find-files "."))
                   (apply invoke "zip" "-X" "-q" "../plugin-publish-plugin-0.9.7.jar"
                          manifest
                          (delete (string-append "./" manifest) (find-files "."))))))))
         (replace 'install
           (lambda* (#:key outputs inputs #:allow-other-keys)
             (let* ((repo (string-append (assoc-ref outputs "out") "/lib/m2"))
                    (directory
                     (string-append repo "/com/gradle/publish/plugin-publish-plugin/0.9.7"))
                    (model-directory "/org/apache/maven/maven-model/3.0.4"))
               (install-file "plugin-publish-plugin-0.9.7.jar" directory)
               (call-with-output-file
                   (string-append directory "/plugin-publish-plugin-0.9.7.pom")
                 (lambda (port)
                   (display "<project xmlns=\"http://maven.apache.org/POM/4.0.0\">
  <modelVersion>4.0.0</modelVersion>
  <groupId>com.gradle.publish</groupId>
  <artifactId>plugin-publish-plugin</artifactId>
  <version>0.9.7</version>
  <dependencies>
    <dependency>
      <groupId>org.apache.maven</groupId>
      <artifactId>maven-model</artifactId>
      <version>3.0.4</version>
      <exclusions>
        <exclusion><groupId>*</groupId><artifactId>*</artifactId></exclusion>
      </exclusions>
    </dependency>
  </dependencies>
</project>
" port)))
               (mkdir-p (dirname (string-append repo model-directory)))
               (install-file
                (string-append (assoc-ref inputs "maven-model") "/lib/m2"
                               model-directory "/maven-model-3.0.4.jar")
                (string-append repo model-directory))
               ;; The effective dependencies of Maven Model 3.0.4.
               (call-with-output-file
                   (string-append repo model-directory "/maven-model-3.0.4.pom")
                 (lambda (port)
                   (display "<project xmlns=\"http://maven.apache.org/POM/4.0.0\">
  <modelVersion>4.0.0</modelVersion>
  <groupId>org.apache.maven</groupId>
  <artifactId>maven-model</artifactId>
  <version>3.0.4</version>
  <dependencies>
    <dependency>
      <groupId>org.codehaus.plexus</groupId>
      <artifactId>plexus-utils</artifactId>
      <version>3.3.0</version>
    </dependency>
  </dependencies>
</project>
" port))))))
         (delete 'generate-jar-indices)
         (delete 'reorder-jar-content)
         (delete 'strip-jar-timestamps))))
    (home-page "https://plugins.gradle.org/plugin/com.gradle.plugin-publish/0.9.7")
    (synopsis "Reconstructed Gradle plugin-publish plugin for bootstrap builds")
    (description
     "A reconstruction of the plugin-publish plugin from its 0.9.1 source
archive and the behavior of the 0.9.7 release, with its bundled dependencies
compiled separately from their Maven source archives.")
    (license #f)))
