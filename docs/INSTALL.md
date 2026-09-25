INSTALL
===============================================================================

The installation process is composed of 3 basic steps:

* Step 1: **Deploy** the extension into the host server
* Step 2: **[Load](load.md#step-1-load-the-extension)** the extension in the PostgreSQL instance
* Step 3: **[Create](load.md#step-2-create-the-extension)** and **Initialize** the extension inside the database

Two versions are available — `stable` (production) and `latest` (new features).
For the list of supported PostgreSQL versions and compatibility, see [Support].

There are multiple ways to install the extension :

* [Install on RedHat / Rocky Linux]
* [Install on Fedora]
* [Install on Debian / Ubuntu]
* [Install on SUSE]
* [Install with Ansible]
* [Install With PGXN]
* [Install from source]
* [Install with docker]
* [Install as a black box]
* [Install with Django]
* [Install on MacOS]
* [Install on Windows]
* [Install on PostgreSQL Forks]
* [Install in the cloud]
* [Load the extension]
* [Uninstall]

Loading and creating the extension is covered on a dedicated page and works the
same way whatever the installation method you choose: see [Load the extension].

If you're having any problem, check the [Troubleshooting] section.

[Install on RedHat / Rocky Linux]: #install-on-redhat-rocky-linux-alma-linux
[Install on Fedora]: #install-on-fedora
[Install on Debian / Ubuntu]: #install-on-debian-ubuntu
[Install on SUSE]: #install-on-suse
[Install with Ansible]: #install-with-ansible
[Install from source]: #install-from-source
[Install with docker]: #install-with-docker
[Install as a black box]: #install-as-a-black-box
[Install with Django]: #install-with-django
[Uninstall]: #uninstall
[Load the extension]: load.md
[Support]: support.md
[Install With PGXN]: #install-with-pgxn
[Install on MacOS]: #install-on-macos
[Install on Windows]: #install-on-windows
[Install on PostgreSQL Forks]: #install-on-postgresql-forks
[Install in the cloud]: #install-in-the-cloud
[Troubleshooting]: #addendum-troubleshooting

Install on RedHat / Rocky Linux / Alma Linux
------------------------------------------------------------------------------

!!! warning "New RPM repository !"

    DO NOT use the package provided by the PGDG RPM repository.
    It is obsolete.

_Step 0:_ Add the [DaLibo Labs RPM repository] to your system.

```console
sudo dnf install https://yum.dalibo.org/labs/dalibo-labs-4-1.noarch.rpm
```

[Dalibo Labs RPM repository]: https://yum.dalibo.org/labs/

Alternatively you can download the `latest` version from the
[Gitlab Package Registry].

_Step 1:_ Deploy

```console
sudo yum install postgresql_anonymizer_16
```

(Replace `16` with the major version of your PostgreSQL instance.)

_Then_ **[load the extension](load.md)** to finish the setup.

Install on Fedora
------------------------------------------------------------------------------

The extension is packaged natively for Fedora, so there is no repository to add.

_Step 1:_ Deploy

```console
sudo dnf install postgresql16-anonymizer
```

<!-- rumdl-disable MD051 -->

This also pulls in the matching `postgresql16-server` package. Fedora packages
the extension for PostgreSQL 16 only, under versioned package names; this is
independent of the default PostgreSQL version of your Fedora release (Fedora 44
ships PostgreSQL 18). For another major version, use
[our own RPM packages](#install-on-redhat-rocky-linux-alma-linux) or install
[from source](#install-from-source).

<!-- rumdl-enable MD051 -->

!!! note

    Fedora ships the version that was current when the release was built, so
    it may lag behind the latest upstream release. For a more recent version,
    install [our own RPM packages](#install-on-redhat-rocky-linux-alma-linux)
    or [from source](#install-from-source).

_Then_ **[load the extension](load.md)** to finish the setup.

Install on Debian / Ubuntu
------------------------------------------------------------------------------

> This is the recommended way to install the `stable` version

_Step 0:_ Add the [DaLibo Labs DEB Repo] to your system.

```console
apt install curl lsb-release
echo deb http://apt.dalibo.org/labs $(lsb_release -cs)-dalibo main > /etc/apt/sources.list.d/dalibo-labs.list
curl -fsSL -o /etc/apt/trusted.gpg.d/dalibo-labs.gpg https://apt.dalibo.org/labs/debian-dalibo.gpg
apt update
```

[Dalibo Labs DEB Repo]: https://apt.dalibo.org/labs/

Alternatively you can download the `latest` version from the
[Gitlab Package Registry].

[Gitlab Package Registry]: https://gitlab.com/dalibo/postgresql_anonymizer/-/packages

_Step 1:_ Deploy

```console
sudo apt install postgresql_anonymizer_16
```

(Replace `16` with the major version of your PostgreSQL instance.)

_Then_ **[load the extension](load.md)** to finish the setup.

Install on SUSE
------------------------------------------------------------------------------

This procedure works with the official PostgreSQL packages from the
[Postgres Zypper Repository].

[Postgres Zypper Repository]: https://zypp.postgresql.org/

_Step 0:_ Download the latest version from the [PostgreSQL Anonymizer Package Registry]

[PostgreSQL Anonymizer Package Registry]: https://gitlab.com/dalibo/postgresql_anonymizer/-/packages

Rename the downloaded file as `postgresql_anonymizer_16.rpm`

(Replace `16` with the major version of your PostgreSQL instance.)

_Step 1:_ Deploy

```console
sudo zypper install postgresql_anonymizer_16.rpm
```

_Then_ **[load the extension](load.md)** to finish the setup.

Install with Ansible
------------------------------------------------------------------------------

> This method will install the `stable` extension

_Step 1a:_ Install the [Dalibo PostgreSQL Essential Ansible Collection]

```console
ansible-galaxy collection install dalibo.advanced
```

[Dalibo PostgreSQL Essential Ansible Collection]: https://galaxy.ansible.com/ui/repo/published/dalibo/advanced/


_Step 1b:_ Write a playbook (e.g. `anon.yml`) to the `postgresql_anonymizer`
role to the database servers. For instance:

```yaml
---
- name: Install the PostgreSQL Anonymizer extension on all hosts of the pgsql group
  hosts: pgsql
  roles:
    - dalibo.advanced.anon
```

_Step 1c:_ Launch the playbook

```console
ansible-playbook anon.yml
```

_Then_ **[load the extension](load.md)** to finish the setup.

Install With [PGXN](https://pgxn.org/)
------------------------------------------------------------------------------

!!! warning

    This method is not available currently but you can use the
    "Install From Source" method below which is very similar.

Install From Source
------------------------------------------------------------------------------

[PGRX System Requirements]: https://github.com/pgcentralfoundation/pgrx?tab=readme-ov-file#system-requirements

> This is the recommended way to install the `latest` extension

!!! Important

    Building the extension requires a full Rust development
    environment. It is not recommended to build it on a production server.

Before anything else, you need to install the [PGRX System Requirements] and
install and initialise PGRX itself using

```console
cargo install cargo-pgrx --version 0.14.3 --locked
cargo pgrx init
```

!!! note

    You may need to specify your pg_config location in the second command
    by using the `--pg{version}` flag
    (e.g. `--pg16 /usr/lib/postgresql/16/bin/pg_config`).


_Step 0:_ Download the source from the
[official repository on Gitlab](https://gitlab.com/dalibo/postgresql_anonymizer/),
either the archive of the [latest release](https://gitlab.com/dalibo/postgresql_anonymizer/-/releases),
or clone the `latest` branch:

```console
git clone https://gitlab.com/dalibo/postgresql_anonymizer.git
```

_Step 1:_ Build the project like any other PostgreSQL extension:

```console
make extension
sudo make install
```

**NOTE**: If you have multiple versions of PostgreSQL on the server or if the
package does not build/install correctly, you may
need to specify which version is your target by defining the `PG_CONFIG` and
`PGVER` env variable like this:

```console
make extension PG_CONFIG=/usr/lib/postgresql/14/bin/pg_config PGVER=pg14
sudo make install PG_CONFIG=/usr/lib/postgresql/14/bin/pg_config PGVER=pg14
```

_Then_ **[load the extension](load.md)** to finish the setup.





Install with Docker
------------------------------------------------------------------------------

If you can't (or don't want to) install the PostgreSQL Anonymizer extension
directly inside your instance, then you can use the docker image :

```console
docker pull registry.gitlab.com/dalibo/postgresql_anonymizer:stable
```

The image is available with 2 two tags:

* `latest` (default) contains the current developments
* `stable` is the based on the previous release

You can run the docker image like the regular [postgres docker image].

[postgres docker image]: https://hub.docker.com/_/postgres

For example:

Launch a postgres docker container

```console
docker run -d -e POSTGRES_PASSWORD=x -p 6543:5432 registry.gitlab.com/dalibo/postgresql_anonymizer
```

then connect:

```console
export PGPASSWORD=x
psql --host=localhost --port=6543 --user=postgres
```

The extension is already created and initialized, you can use it directly:

```sql
# SELECT anon.partial_email('daamien@gmail.com');
     partial_email
-----------------------
 da******@gm******.com
(1 row)
```


**Note:** The docker image is based on the latest PostgreSQL version and we do
not plan to provide a docker image for each version of PostgreSQL. However you
can build your own image based on the version you need like this:

```shell
DOCKER_PG_MAJOR_VERSION=16 make docker_image
```

Install as a "Black Box"
------------------------------------------------------------------------------

see [Anonymous Dumps]

[Anonymous Dumps]: anonymous_dumps.md

Install With Django
------------------------------------------------------------------------------

Django PostgreSQL Anonymizer provides seamless integration with the PostgreSQL
Anonymizer extension, enabling you to anonymize data at the database level
with zero performance overhead. Ideal for development workflows, safe data
sharing, and reducing privacy risks.

See <https://django-postgres-anonymizer.readthedocs.io/>


Install on MacOS
------------------------------------------------------------------------------

**WE DO NOT PROVIDE COMMUNITY SUPPORT FOR THIS EXTENSION ON MACOS SYSTEMS.**

However it should be possible to build the extension if you install the
[PGRX Mac OS system requirements] and then follow the regular
[install from source] procedure.

[PGRX Mac OS system requirements]: https://github.com/pgcentralfoundation/pgrx?tab=readme-ov-file#system-requirements

Install on Windows
------------------------------------------------------------------------------

At the moment there's no native build of PostgreSQL Anonymizer for Windows.

However it is possible to run PostgreSQL inside a WSL2 container, which is
basically an Ubuntu subsystem running on Windows. You can then install
PostgreSQL Anonymizer inside the WSL2 container like you would on a regular
Ubuntu server.

Please read the Windows documentation for more details:

* [Install WSL2]
* [Install PostgreSQL in WSL2]

[Install WSL2]: https://learn.microsoft.com/windows/wsl/install
[Install PostgreSQL in WSL2]: https://learn.microsoft.com/windows/wsl/tutorials/wsl-database#install-postgresql

If you need native builds for Windows, please consider sponsoring the project !


Install on PostgreSQL Forks
------------------------------------------------------------------------------

The extension is also available for PostgreSQL forks and PostgreSQL-compatible
software, such as:

* [EDB Postgres]
* [Postgres Pro Enterprise]
* [Tanzu Greenplum]
* [Yugabytes]

Please refer to their own documentation on how to activate the extension as they
might have a platform-specific install procedure.

[EDB Postgres]: https://www.enterprisedb.com/docs/pg_extensions/pg_anonymizer/
[Postgres Pro Enterprise]: https://postgrespro.com/docs/enterprise/current/pgpro-anonymizer
[Tanzu Greenplum]: https://techdocs.broadcom.com/us/en/vmware-tanzu/data-solutions/tanzu-greenplum/7/greenplum-database/ref_guide-modules-postgresql_anonymizer.html
[Yugabytes]: https://docs.yugabyte.com/stable/additional-features/pg-extensions/extension-pganon/


Install in the cloud
------------------------------------------------------------------------------

This extension must be installed with superuser privileges, which is something
that most Database As A Service platforms (DBaaS), such as Amazon RDS or
Microsoft Azure SQL, do not allow. They must add the extension to their catalog
in order for you to use it.

At the time we are writing this (Jan. 2026), the following platforms provide
PostgreSQL Anonymizer:

* [Aiven]
* [Alibaba Cloud]
* [Crunchy Bridge]
* [Google Cloud SQL]
* [IBM Cloud]
* [Microsoft Azure Database]
* [Neon]
* [Postgres.ai]
* [Scalingo]
* [Yandex]

[Aiven]: https://aiven.io/blog/using-postgresql-anonymizer-to-safely-share-data-with-llms
[Alibaba Cloud]: https://www.alibabacloud.com/help/en/rds/apsaradb-rds-for-postgresql/extensions-supported-by-apsaradb-rds-for-postgresql
[Crunchy Bridge]: https://access.crunchydata.com/documentation/postgresql-anonymizer/latest/
[Google Cloud SQL]: https://cloud.google.com/sql/docs/postgres/extensions#postgresql_anonymizer
[IBM Cloud]: https://cloud.ibm.com/docs/databases-for-postgresql?topic=databases-for-postgresql-data-masking
[Microsoft Azure Database]: https://learn.microsoft.com/fr-fr/azure/postgresql/flexible-server/concepts-extensions
[Neon]: https://neon.tech/docs/extensions/postgresql-anonymizer
[Postgres.ai]: https://postgres.ai/docs/database-lab/masking
[Scalingo]: https://doc.scalingo.com/databases/postgresql/guides/postgresql-anonymizer
[Yandex]: https://yandex.cloud/en/docs/managed-postgresql/operations/extensions/pg_anon

Please refer to their own documentation on how to activate the extension as they
might have a platform-specific install procedure.

If your favorite DBaaS provider is not present in the list above, there is not
much we can do about it... Although we have open discussions with most major
actors in this domain, we DO NOT have internal knowledge on whether or not they
will support it in the near future. If privacy and anonymity are a concern to
you, we encourage you to contact the customer service of these platforms and
ask them directly if they plan to add this extension to their catalog.


Addendum: Troubleshooting
------------------------------------------------------------------------------

If you are having difficulties, you may have missed a step during the
installation processes. Here's a quick checklist to help you:

### Check that the extension is present

First, let's see if the extension was correctly deployed:

```console
ls $(pg_config --sharedir)/extension/anon
ls $(pg_config --pkglibdir)/anon.so
```

If you get an error, the extension is probably not present on host server.
Go back to step 1.

### Check that the extension is loaded

Now connect to your database and look at the configuration with:

```sql
SHOW shared_preload_libraries;
SHOW session_preload_libraries;
SHOW local_preload_libraries;
```

If you don't see `anon` in any of these parameters, go back to step 2.

### Check that the extension is created

Again connect to your database and type:

```sql
SELECT * FROM pg_extension WHERE extname= 'anon';
```

If the result is empty, the extension is not declared in your database.
Go back to step 3.

### Check that the extension is initialized

Finally, look at the state of the extension:

```sql
SELECT anon.is_initialized();
```

If the result is not `t`, the extension data is not present.
Go back to step 3.


Uninstall
-------------------------------------------------------------------------------

_Step 1:_ Remove all rules

```sql
SELECT anon.remove_masks_for_all_columns();
SELECT anon.remove_masks_for_all_roles();
```

Although this step is not mandatory, it is highly recommended.

In some situations ever, it may be useful to keep the masking rules inside
the database schema even if the anon extension is removed ! Keep in mind
that [pg_dump] and [pg_restore] both have an option `--no-security-labels`
to exclude the masking rules when you want to import/export the database.

[pg_dump]: https://www.postgresql.org/docs/current/app-pgdump.html
[pg_restore]: https://www.postgresql.org/docs/current/app-pgrestore.html

_Step 2:_ Drop the extension

```sql
DROP EXTENSION anon;
```

_Step 3:_ Unload the extension

Reverse the [load step](load.md). If you preloaded `anon` globally with
`shared_preload_libraries`:

```sql
ALTER SYSTEM RESET shared_preload_libraries;
```

then restart PostgreSQL. If you loaded it per-database instead:

```sql
ALTER DATABASE foo RESET session_preload_libraries;
```



_Step 4:_ Uninstall the extension

For Redhat / Rocky:

```console
sudo yum remove postgresql_anonymizer_17
```

Replace 17 by the version of your postgresql instance.
