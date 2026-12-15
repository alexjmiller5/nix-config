{
  lib,
  buildPythonApplication,
  fetchPypi,
  hatchling,
  attrs,
  httpx,
  keyring,
  platformdirs,
  python-dateutil,
  rich,
  typer,
  pytestCheckHook,
}:

buildPythonApplication rec {
  pname = "publicdotcom-cli";
  version = "1.3.8";
  pyproject = true;

  src = fetchPypi {
    pname = "publicdotcom_cli";
    inherit version;
    hash = "sha256-JkxHq9FCH0Dxj+iHNs+oKcW1MvduH8e8C2opsJEaAZ0=";
  };

  build-system = [ hatchling ];
  dependencies = [
    attrs
    httpx
    keyring
    platformdirs
    python-dateutil
    rich
    typer
  ];

  nativeCheckInputs = [ pytestCheckHook ];
  pythonImportsCheck = [ "publicdotcom_cli.cli" ];

  meta = {
    description = "Official command-line client for the Public.com Trading API";
    homepage = "https://github.com/PublicDotCom/publicdotcom-cli";
    license = lib.licenses.asl20;
    mainProgram = "public";
  };
}
