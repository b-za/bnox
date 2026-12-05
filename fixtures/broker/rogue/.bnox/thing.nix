# a thing that names cells outside its space, an undeclared split and an
# offer without placeholders: the host must refuse each
{
  nats = true;
  components = [ "main" ];
  space = {
    splits.event.main = { };
    own.publish = [
      "event.*.*.shop.main.>"
      "command.*.*.rogue.nope.x"
    ];
    offers.bad.publish = [ "event.x.bg.rogue.main.go" ];
  };
}
