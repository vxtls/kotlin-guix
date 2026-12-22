;;; FindBugs and the historical Java libraries needed by its engine.

(define-module (findbugs)
  #:use-module (gnu packages compression)
  #:use-module (gnu packages java)
  #:use-module (gnu packages java-xml)
  #:use-module (guix build-system ant)
  #:use-module (guix download)
  #:use-module (guix gexp)
  #:use-module ((guix licenses) #:prefix license:)
  #:use-module (guix packages))

(define (source-archive url hash)
  (origin
    (method url-fetch)
    (uri url)
    (sha256 (base32 hash))))

(define (maven-sources path hash)
  (source-archive
   (string-append "https://repo.maven.apache.org/maven2/" path) hash))

;; This Apache revision merges the FindBugs changes from BCEL-163,
;; including ObjectType.getInstance used by FindBugs 2.0.1.
(define %bcel-commit "fccd1a0ce4cd7a3b400fa04a6f0f380af57a2bcb")
(define %bcel-version "5.3-findbugs-20130511")
(define %asm-commit "7241093f595670ff4cc22e5d26ffefbad86c96d7")

(define-public java-findbugs-2.0.1
  (package
    (name "java-findbugs")
    (version "2.0.1")
    (source
     (source-archive
      "https://downloads.sourceforge.net/project/findbugs/findbugs/2.0.1/findbugs-2.0.1-source.zip"
      "0xnrgrlv7y8rg0d3mpcwymvdvdckpwm8ay7id35wrz7bwkjqlidk"))
    (build-system ant-build-system)
    (native-inputs
     `(("unzip" ,unzip)
       ("bcel-source"
        ,(source-archive
          (string-append "https://codeload.github.com/apache/commons-bcel/tar.gz/"
                         %bcel-commit)
          "1gy9am609ldjqbfjpf5n1ccqs7dy1ni29v44sjy9nf77f30yc5zp"))
       ("asm-source"
        ,(source-archive
          (string-append "https://gitlab.ow2.org/asm/asm/-/archive/" %asm-commit
                         "/asm-" %asm-commit ".tar.gz")
          "08yxh5vgy8f8q86plhwm4qxa3kl4q4s3rrcys92qsrg9ni9szcb5"))
       ("jaxen-source"
        ,(source-archive
          "https://archive.debian.org/debian/pool/main/libj/libjaxen-java/libjaxen-java_1.1.1.orig.tar.gz"
          "1jhbg5cn1q0vyj49isglmsg4fmiy90f487dv2qvpxa0dl82fcjpj"))
       ("dom4j-source"
        ,(maven-sources "dom4j/dom4j/1.6.1/dom4j-1.6.1-sources.jar"
                        "0b920xfplamn60hvllqjavyq4bqpj0cb0wqf8sz3f6lrh1gjfdsd"))
       ("jdom-source"
        ,(source-archive
          "https://www.jdom.org/dist/source/archive/jdom-1.0.tar.gz"
          "0xszn5c3mdyw2z53abk9mfskg4dp86wrj3cai6ysk4cgkwn7mdzx"))
       ("xml-apis-source"
        ,(maven-sources "xml-apis/xml-apis/2.0.2/xml-apis-2.0.2-sources.jar"
                        "1mhmi5qfv7nhfmb5iwvlgwmy7kli3g1akw8mndfn0wdfzlp12qvk"))
       ("relaxng-source"
        ,(source-archive
          "https://deb.debian.org/debian/pool/main/libr/librelaxng-datatype-java/librelaxng-datatype-java_1.0+ds1.orig.tar.gz"
          "0pnr67hjkrn60jrs79h08v5vi1vym24ha2q5mh56lrxjvkdrqagq"))
       ("commons-lang-source"
        ,(maven-sources "commons-lang/commons-lang/2.4/commons-lang-2.4-sources.jar"
                        "0mg9naswf9fzlqsj9kiymdjc774paaflw48gp7ml0r9d2ajk7swc"))
       ("jcip-source"
        ,(maven-sources "net/jcip/jcip-annotations/1.0/jcip-annotations-1.0-sources.jar"
                        "0kl11669rs5g9zcxalshkgpzi58smbpkis1d6wjqmkz377j6mbg3"))
       ;; The 2.0.1 releases of these two libraries carry their Java sources.
       ;; The build extracts only the .java members of both archives.
       ("jsr305-source"
        ,(maven-sources "com/google/code/findbugs/jsr305/2.0.1/jsr305-2.0.1.jar"
                        "0s74pv8qjc42c7q8nbc0c3b1hgx0bmk3b8vbk1z80p4bbgx56zqy"))
       ("jformatstring-source"
        ,(maven-sources "com/google/code/findbugs/jFormatString/2.0.1/jFormatString-2.0.1.jar"
                        "0jv3ls7ibndqflyja734higv2g96kig4bifizs92dkh89crxsb91"))))
    (inputs
     `(("java7" ,icedtea-7 "jdk")
       ("jaxp" ,java-jaxp)
       ("xerces" ,java-xerces)
       ("xml-resolver" ,java-apache-xml-commons-resolver)
       ("xom" ,java-xom)
       ("xpp3" ,java-xpp3)
       ("xmlpull2" ,java-xmlpull2)
       ("xsdlib" ,java-xsdlib)))
    (arguments
     (list
      #:jdk icedtea-8
      #:phases
      #~(modify-phases %standard-phases
          (delete 'configure)
          (add-after 'unpack 'unpack-dependencies
            (lambda* (#:key inputs #:allow-other-keys)
              (for-each delete-file (find-files "." "\\.jar$"))
              (for-each
               (lambda (name)
                 (mkdir-p (string-append "sources/" name))
                 (invoke "tar" "-xf" (assoc-ref inputs (string-append name "-source"))
                         "--strip-components=1" "-C" (string-append "sources/" name)))
               '("bcel" "asm" "jdom" "jaxen" "relaxng"))
              (for-each
               (lambda (name)
                 (invoke "unzip" "-q" (assoc-ref inputs (string-append name "-source"))
                         "*.java" "-d" (string-append "sources/" name)))
               '("dom4j" "xml-apis" "commons-lang" "jcip" "jsr305"
                 "jformatstring"))
              (for-each delete-file (find-files "sources" "\\.jar$"))))
          (add-before 'build 'configure-analysis-classpath
            (lambda _
              ;; ASM 3.3 cannot read the Java 8 runtime classes. Let the
              ;; launcher select an older standard library for analysis.
              (substitute* "src/java/edu/umd/cs/findbugs/classfile/impl/ClassPathBuilder.java"
                (("SystemProperties.getProperty\\(\"sun.boot.class.path\"\\)")
                 (string-append "SystemProperties.getProperty(\"findbugs.boot.class.path\", "
                                "SystemProperties.getProperty(\"sun.boot.class.path\"))")))))
          (replace 'build
            (lambda* (#:key inputs #:allow-other-keys)
              (define (java-sources directory)
                (find-files directory "\\.java$"))
              (define (java-sources-in directory)
                (filter (lambda (file) (string=? (dirname file) directory))
                        (java-sources directory)))
              (define* (compile name sources
                                #:key (classpath '()) (options '()) (level "1.5"))
                (let ((classes (string-append "classes/" name))
                      (rt (string-append (assoc-ref inputs "java7") "/jre/lib/rt.jar")))
                  (mkdir-p classes)
                  (format #t "Compiling ~a from ~a Java files~%" name (length sources))
                  (apply invoke "javac" "-encoding" "ISO-8859-1"
                         "-source" level "-target" level
                         "-bootclasspath" rt
                         "-classpath" (string-join (cons classes classpath) ":")
                         "-d" classes (append options sources))
                  classes))
              (define (make-jar name classes)
                (invoke "jar" "cf" (string-append "jars/" name ".jar") "-C" classes "."))
              (define (copy-resources source destination pattern)
                (for-each
                 (lambda (file)
                   (let ((target (string-append destination
                                                 (substring file (string-length source)))))
                     (mkdir-p (dirname target))
                     (copy-file file target)))
                 (find-files source pattern)))
              (let* ((bcel (compile "bcel" (java-sources "sources/bcel/src/main/java")
                                    #:level "1.7"))
                     (asm-dir "sources/asm/src/org/objectweb/asm")
                     (asm (compile "asm"
                                   (append (java-sources-in asm-dir)
                                           (java-sources (string-append asm-dir "/signature")))))
                     (asm-tree (compile "asm-tree" (java-sources-in (string-append asm-dir "/tree"))
                                        #:classpath (list asm)))
                     (asm-commons (compile "asm-commons"
                                           (java-sources (string-append asm-dir "/commons"))
                                           #:classpath (list asm asm-tree)))
                     (lang (compile "commons-lang" (java-sources "sources/commons-lang/org")
                                    #:level "1.4"))
                     (jsr305 (compile "jsr305" (java-sources "sources/jsr305")))
                     (jformatstring
                      (compile "jFormatString" (java-sources "sources/jformatstring")))
                     (jcip (compile "jcip-annotations" (java-sources "sources/jcip")))
                     (xerces (search-input-file inputs "/share/java/xercesImpl.jar"))
                     (xom (search-input-file inputs "/share/java/xom.jar"))
                     (jdom-sources (java-sources "sources/jdom/src/java/org"))
                     (jaxen-dir "sources/jaxen/src/java/main/org/jaxen")
                     (jaxen-sources (java-sources jaxen-dir))
                     ;; Compile the JDOM model, then use it to build the XPath
                     ;; adapters that JDOM and dom4j need during compilation.
                     (jdom-bootstrap
                      (compile "jdom-bootstrap"
                               (filter (lambda (file)
                                         (not (string-suffix? "/JaxenXPath.java" file)))
                                       jdom-sources)
                               #:classpath (list xerces)))
                     (jaxen-bootstrap
                      (compile "jaxen-bootstrap"
                               (filter (lambda (file)
                                         (not (or (string-prefix? (string-append jaxen-dir "/dom4j/")
                                                                  file)
                                                  (string-prefix? (string-append jaxen-dir "/xom/")
                                                                  file))))
                                       jaxen-sources)
                               #:classpath (list jdom-bootstrap xerces)))
                     (jdom (compile "jdom" jdom-sources
                                    #:classpath (list jaxen-bootstrap xerces)))
                     ;; The original dom4j build uses DOM Level 2 via its endorsed
                     ;; xml-apis 2.0.2 input. Use those interfaces at compile time.
                     (dom-level-2
                      (compile "dom-level-2"
                               (java-sources-in "sources/xml-apis/org/w3c/dom")
                               #:level "1.4"))
                     (relaxng (compile "relaxngDatatype" (java-sources "sources/relaxng/src")))
                     (dom4j
                      (compile "dom4j"
                               (append (java-sources "sources/dom4j/org")
                                       (java-sources (string-append jaxen-dir "/dom4j")))
                               #:options (list (string-append "-Xbootclasspath/p:" dom-level-2))
                               #:classpath
                               (list jaxen-bootstrap xerces relaxng
                                     (search-input-file inputs "/share/java/xsdlib.jar")
                                     (search-input-file inputs "/share/java/xpp3-1.1.4.jar")
                                     (search-input-file inputs
                                                        "/share/java/PullParser-standard-2.1.10.jar"))))
                     (jaxen (compile "jaxen" jaxen-sources
                                     #:classpath (list dom4j jdom xom xerces)))
                     (findbugs
                      (compile "findbugs"
                               (filter (lambda (file)
                                         ;; The Apple EAWT adapter is only loaded on macOS.
                                         (not (string-suffix? "/OSXAdapter.java" file)))
                                       (append (java-sources "src/java")
                                               (java-sources "src/gui")))
                               #:classpath (list bcel asm asm-tree asm-commons lang jsr305
                                                 jformatstring jcip dom4j jaxen))))
                (mkdir-p "jars")
                ;; Publish the dom4j adapter only with the full Jaxen library.
                (delete-file-recursively (string-append dom4j "/org/jaxen"))
                (for-each (lambda (source)
                            (copy-resources source findbugs "\\.(properties|png|html|db|xsl)$"))
                          '("src/java" "src/gui" "src/xsl"))
                (copy-resources "etc" findbugs "(\\.xsd|^bugrank\\.txt|^findbugs\\.xml|^messages[^/]*\\.xml)$")
                ;; Preserve release metadata from 2.0.1. Version -props would
                ;; otherwise use the build clock.
                (call-with-output-file
                    (string-append findbugs "/edu/umd/cs/findbugs/version.properties")
                  (lambda (port)
                    (display "release.number=2.0.1
release.date=19:56:04 EDT, 12 July, 2012
plugin.release.date=07/12/2012 07:56 PM EDT
eclipse.ui.version=2.0.1.20120712
findbugs.svn.revision=14425
" port)))
                (for-each (lambda (name)
                            (make-jar name (string-append "classes/" name)))
                          '("bcel" "asm" "asm-tree" "asm-commons" "commons-lang"
                            "jsr305" "jFormatString" "jcip-annotations"
                            "jdom" "relaxngDatatype" "dom4j" "jaxen" "findbugs"))
                ;; Match the release annotations JAR's contents.
                (mkdir-p "classes/annotations/edu/umd/cs/findbugs")
                (copy-recursively (string-append findbugs "/edu/umd/cs/findbugs/annotations")
                                  "classes/annotations/edu/umd/cs/findbugs/annotations")
                (copy-resources "src/java/edu/umd/cs/findbugs/annotations"
                                "classes/annotations/edu/umd/cs/findbugs/annotations"
                                "\\.java$")
                (copy-recursively (string-append jsr305 "/javax") "classes/annotations/javax")
                (copy-recursively (string-append jcip "/net") "classes/annotations/net")
                (make-jar "annotations" "classes/annotations"))))
          (replace 'check
            (lambda* (#:key inputs tests? #:allow-other-keys)
              (when tests?
                (call-with-output-file "FindBugsSmoke.java"
                  (lambda (port)
                    (display "public class FindBugsSmoke {
    public static int length() {
        String value = null;
        return value.length();
    }
}
" port)))
                (invoke "javac" "-source" "1.5" "-target" "1.5" "FindBugsSmoke.java")
                (invoke "java" (string-append "-Dfindbugs.boot.class.path="
                                              (assoc-ref inputs "java7") "/jre/lib/rt.jar")
                        "-cp" (string-join (find-files "jars" "\\.jar$") ":")
                        "-Dfindbugs.home=jars" "edu.umd.cs.findbugs.FindBugs2"
                        "-xml" "-output" "smoke.xml" "FindBugsSmoke.class")
                (invoke "grep" "-q" "<Errors errors=\"0\" missingClasses=\"0\"" "smoke.xml")
                (invoke "grep" "-q" "type=\"NP_ALWAYS_NULL\"" "smoke.xml"))))
          (replace 'install
            (lambda* (#:key inputs outputs #:allow-other-keys)
              (define (install-artifact group artifact version dependencies)
                (let* ((out (assoc-ref outputs "out"))
                       (directory (string-append out "/lib/m2/"
                                                 (string-join (string-split group #\.) "/")
                                                 "/" artifact "/" version))
                       (base (string-append directory "/" artifact "-" version)))
                  (mkdir-p directory)
                  (copy-file (string-append "jars/" artifact ".jar")
                             (string-append base ".jar"))
                  ((generate-pom.xml (string-append base ".pom") group artifact version
                                      #:dependencies dependencies))))
              (let* ((group "com.google.code.findbugs")
                     (version #$version)
                     (bcel-version #$%bcel-version)
                     (dependencies
                      `((,group "bcel" ,bcel-version)
                        (,group "jsr305" ,version) (,group "jFormatString" ,version)
                        ("asm" "asm" "3.3") ("asm" "asm-tree" "3.3")
                        ("asm" "asm-commons" "3.3") ("commons-lang" "commons-lang" "2.4")
                        ("dom4j" "dom4j" "1.6.1") ("jaxen" "jaxen" "1.1.1")
                        ("net.jcip" "jcip-annotations" "1.0")))
                     (out (assoc-ref outputs "out"))
                     (licenses (string-append out "/share/doc/findbugs-" version "/licenses"))
                     (bin (string-append out "/bin")))
                (for-each (lambda (artifact)
                            (apply install-artifact (append artifact '(()))))
                          (append dependencies
                                  '(("jdom" "jdom" "1.0")
                                    ("relaxngDatatype" "relaxngDatatype" "1.0"))))
                (install-artifact group "annotations" version '())
                (install-artifact group "findbugs" version dependencies)
                (install-file "sources/asm/LICENSE.txt" (string-append licenses "/asm"))
                (install-file "sources/bcel/LICENSE.txt" (string-append licenses "/bcel"))
                (install-file "sources/bcel/NOTICE.txt" (string-append licenses "/bcel"))
                (install-file "sources/jdom/LICENSE.txt" (string-append licenses "/jdom"))
                (install-file "sources/jaxen/LICENSE.txt" (string-append licenses "/jaxen"))
                (install-file "sources/relaxng/copying.txt"
                              (string-append licenses "/relaxngDatatype"))
                (mkdir-p bin)
                (call-with-output-file (string-append bin "/findbugs")
                  (lambda (port)
                    (format port "#!~a~%exec ~a -Dfindbugs.boot.class.path=~a/jre/lib/rt.jar -Dfindbugs.home=~a -cp '~a' edu.umd.cs.findbugs.LaunchAppropriateUI \"$@\"~%"
                            (which "sh") (which "java") (assoc-ref inputs "java7")
                            (string-append out "/share/findbugs")
                            (string-join
                             (append (find-files (string-append out "/lib/m2") "\\.jar$")
                                     (map (lambda (file) (search-input-file inputs file))
                                          '("/share/java/xercesImpl.jar" "/share/java/xom.jar"
                                            "/share/java/jaxp.jar" "/share/java/xml-resolver.jar"
                                            "/share/java/xsdlib.jar" "/share/java/xpp3-1.1.4.jar"
                                            "/share/java/PullParser-standard-2.1.10.jar")))
                             ":"))))
                (chmod (string-append bin "/findbugs") #o755)
                (mkdir-p (string-append out "/share/findbugs"))
                (for-each
                 (lambda (artifact)
                   (symlink (string-append "../../lib/m2/com/google/code/findbugs/"
                                           artifact "/" version "/" artifact "-" version ".jar")
                            (string-append out "/share/findbugs/" artifact ".jar")))
                 '("annotations" "jsr305"))))))))
    (home-page "https://findbugs.sourceforge.net/")
    (synopsis "Static analysis for Java bytecode")
    (description
     "FindBugs detects common programming errors in compiled Java classes.
This package builds the 2.0.1 engine and its historical libraries from source
and installs them in a local Maven repository.")
    (license (list license:lgpl2.1+ license:gpl2 license:asl2.0 license:bsd-3
                   (license:non-copyleft "file://licenses/LICENSE-dom4j.txt")
                   (license:non-copyleft "file://sources/jdom/LICENSE.txt")
                   (license:non-copyleft "file://licenses/LICENSE-jcip.txt")))))
