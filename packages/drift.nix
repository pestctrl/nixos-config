{
  pkgs,
  fetchFromGitHub
}:
pkgs.buildGoModule rec {
  pname = "drift";
  version = "dev2";

  src = fetchFromGitHub {
    owner = "phlx0";
    repo = "drift";
    rev = "64cfd2319986c1965dd34658bbea83b5329664ba";
    hash = "sha256-PMBJehQriAORHiOnZt8WwmTf/kQHh4pxIWfHylUE9vs=";
  };

  vendorHash = "sha256-xcSoDytK7cQrECa5PVoLunCG5im2YbOd8/0bclvTaq0=";

  # CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
    "-X main.version=${version}"
    "-X main.commit=none"
    "-X main.date=unknown"
  ];

  meta = with pkgs.lib; {
    description = "Terminal screensaver and ambient visualiser";
    homepage = "https://github.com/phlx0/drift";
    license = licenses.mit;
    maintainers = [ ];
    mainProgram = "drift";
  };
}
