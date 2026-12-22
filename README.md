Kotlin bootstrapping
--------------------

This project is an attempt to build the Kotlin compiler and its standard
libraries with no prebuilt version of Kotlin. See the
[Bootstrappable Builds](https://bootstrappable.org) project to understand
why it matters.

Everything available in GUIX is assumed to be bootstrappable

## Status

The build works up to Kotlin 1.1.2-5 (2017-06-12).


## How to build

Gradle 4.2.1 uses the source-built Zinc package from the adjacent
`scala-guix` checkout.

    guix time-machine -C channels.scm -- build -L . -L ../scala-guix -f kotlin.scm

To build the Gradle distribution on its own:

    guix time-machine -C channels.scm -- build -L . -L ../scala-guix -e '(@@ (kotlin) gradle-4.2.1)'

## Credits

This project includes contributions from Emmanuel Bourg, Julien Lepiller and TarCV.
